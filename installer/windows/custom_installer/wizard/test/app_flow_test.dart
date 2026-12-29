import 'dart:async';
import 'dart:io';

import 'package:auradsp_setup/l10n/app_localizations.dart';
import 'package:auradsp_setup/src/app.dart';
import 'package:auradsp_setup/src/args.dart';
import 'package:auradsp_setup/src/engine/install_engine.dart';
import 'package:auradsp_setup/src/engine/models.dart';
import 'package:auradsp_setup/src/engine/update_policy.dart';
import 'package:auradsp_setup/src/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _wizard = WizardManifest(
  version: '0.1.0',
  fullVersion: '0.1.0.1',
  payloadSha256: '',
  payloadFiles: [],
);

InstallManifest _manifest(String dir) => InstallManifest(
  version: '0.1.0',
  fullVersion: '0.1.0.1',
  installDir: dir,
  allUsers: false,
  components: const ['app'],
  files: const [],
  shortcuts: const [],
  installedAtIso: '2026-11-28T00:00:00',
);

class _FakeEngine extends InstallEngine {
  _FakeEngine({required super.args, required super.wizard});

  InstallOptions? options;
  UpdatePlan? plan;
  bool? skipPrivilegedSteps;
  Object? uninstallError;
  EngineResult installResult = const EngineResult(ok: true);
  EngineResult uninstallResult = const EngineResult(ok: true);

  @override
  Future<EngineResult> install(
    InstallOptions options,
    ProgressSink sink, {
    UpdatePlan? plan,
    FileErrorHandler? onFileError,
    bool skipPrivilegedSteps = false,
  }) async {
    this.options = options;
    this.plan = plan;
    this.skipPrivilegedSteps = skipPrivilegedSteps;
    return installResult;
  }

  @override
  Future<EngineResult> uninstall(
    InstallManifest manifest, {
    required bool keepData,
    required ProgressSink sink,
  }) async {
    if (uninstallError != null) throw uninstallError!;
    return uninstallResult;
  }
}

class _FakeTargetInspector implements InstallTargetInspector {
  final List<String> operations = [];
  FileSystemException? writeError;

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
    return const [];
  }

  @override
  Future<String?> readManifest(File file) async {
    operations.add('read:${file.path}');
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
  }

  @override
  Future<void> probeExistingWritable(File file) async {
    operations.add('writable:${file.path}');
  }
}

Future<void> _pumpShell(
  WidgetTester tester, {
  Future<InstalledInfo?> Function()? installedInfoReader,
  Future<int?> Function({required bool autoStart, required bool autoUninstall})?
  elevationRequester,
  bool elevated = false,
  InstallEngine Function()? engineFactory,
  InstallTargetInspector? targetInspector,
  bool Function(String dir)? existingAppChecker,
  SetupArgs? args,
  void Function()? protectedSessionValidator,
  void Function(int code)? exitHandler,
}) async {
  final session = Directory.systemTemp.createTempSync('auradsp-flow-session-');
  addTearDown(() => session.deleteSync(recursive: true));
  final effectiveArgs =
      args ?? SetupArgs.parse(['--session-dir', session.path]);
  tester.view.physicalSize = const Size(960, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: Aurora.theme(),
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SetupShell(
        args: effectiveArgs,
        wizard: _wizard,
        installedInfoReader: installedInfoReader,
        elevationRequester: elevationRequester,
        elevatedChecker: () => elevated,
        engineFactory: engineFactory,
        targetInspector: targetInspector ?? _FakeTargetInspector(),
        existingAppChecker: existingAppChecker ?? (_) => false,
        // INS-60：校验认真实令牌，CI runner 令牌可能已提权；
        // widget 测试默认桩掉，显式传 validator 的用例不受影响。
        protectedSessionValidator: protectedSessionValidator ?? () {},
        exitHandler: exitHandler,
      ),
    ),
  );
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });
  await _pumpFrames(tester);
}

Future<void> _pumpFrames(WidgetTester tester) async {
  for (var frame = 0; frame < 5; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _openOptions(WidgetTester tester) async {
  final license = find.byType(Checkbox).first;
  await tester.ensureVisible(license);
  await tester.tap(license);
  await _pumpFrames(tester);
  expect(tester.widget<Checkbox>(license).value, isTrue);
  final next = find.text('Next');
  expect(next, findsOneWidget);
  final nextButton = find.ancestor(
    of: next,
    matching: find.byType(FilledButton),
  );
  expect(tester.widget<FilledButton>(nextButton).onPressed, isNotNull);
  await tester.ensureVisible(next);
  await tester.tap(next);
  await _pumpFrames(tester);
  expect(find.text('Welcome to AuraDSP'), findsOneWidget);
  expect(find.text('Start install'), findsOneWidget);
}

void main() {
  testWidgets('welcome has one Next action into the original options page', (
    tester,
  ) async {
    await _pumpShell(tester, installedInfoReader: () async => null);

    expect(find.text('Install now'), findsNothing);
    expect(find.text('Custom install'), findsNothing);
    expect(find.text('Next'), findsOneWidget);
    await _openOptions(tester);
    expect(find.text('Start install'), findsOneWidget);
  });

  testWidgets('registered existing app hides the all-users option', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('auradsp-flow-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    await _pumpShell(
      tester,
      installedInfoReader: () async => InstalledInfo(
        fullVersion: '0.1.0.1',
        installDir: '${temp.path}\\AuraDSP',
        allUsers: true,
      ),
      elevated: true,
      engineFactory: () => engine,
    );

    await _openOptions(tester);
    expect(
      find.text('Install for all users (requires administrator)'),
      findsNothing,
    );
    final start = find.text('Start install');
    await tester.ensureVisible(start);
    await tester.tap(start);
    await _pumpFrames(tester);
    expect(engine.options?.allUsers, isTrue);
  });

  testWidgets('old app in the selected target also hides all-users', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('auradsp-flow-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final target = Directory('${temp.path}\\AuraDSP');
    target.createSync(recursive: true);
    File('${target.path}\\auradsp_app.exe').writeAsStringSync('old');
    await _pumpShell(
      tester,
      installedInfoReader: () async => null,
      existingAppChecker: (dir) =>
          dir == target.path &&
          File('${target.path}\\auradsp_app.exe').existsSync(),
    );

    await _openOptions(tester);
    await tester.enterText(find.byType(TextField), temp.path);
    await tester.pump();
    expect(
      find.text('Install for all users (requires administrator)'),
      findsNothing,
    );
  });

  testWidgets(
    'denied elevation skips privileged steps when target is writable',
    (tester) async {
      final temp = Directory.systemTemp.createTempSync('auradsp-flow-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
      final inspector = _FakeTargetInspector();
      var elevationCalls = 0;
      var validatedBeforeProbe = false;
      await _pumpShell(
        tester,
        installedInfoReader: () async => null,
        elevationRequester:
            ({required autoStart, required autoUninstall}) async {
              elevationCalls++;
              return null;
            },
        engineFactory: () => engine,
        targetInspector: inspector,
        protectedSessionValidator: () {
          validatedBeforeProbe = inspector.operations.isEmpty;
        },
      );

      await _openOptions(tester);
      await tester.enterText(find.byType(TextField), temp.path);
      final start = find.text('Start install');
      await tester.ensureVisible(start);
      await tester.tap(start);
      await _pumpFrames(tester);

      expect(validatedBeforeProbe, isTrue);
      expect(elevationCalls, 1);
      // INS-5：拒绝提权必须先弹确认对话框（安装版文案此前是
      // 死代码、拒绝即静默降级）。选「Continue anyway」才降级装。
      expect(find.text('Administrator rights not granted'), findsOneWidget);
      expect(engine.options, isNull);
      await tester.tap(find.text('Continue anyway'));
      await _pumpFrames(tester);
      expect(engine.options, isNotNull);
      expect(engine.skipPrivilegedSteps, isTrue);
    },
  );

  testWidgets('denied elevation dialog retry re-requests, cancel aborts', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('auradsp-flow-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    final inspector = _FakeTargetInspector();
    var elevationCalls = 0;
    await _pumpShell(
      tester,
      installedInfoReader: () async => null,
      elevationRequester:
          ({required autoStart, required autoUninstall}) async {
            elevationCalls++;
            return null;
          },
      engineFactory: () => engine,
      targetInspector: inspector,
      protectedSessionValidator: () {},
    );

    await _openOptions(tester);
    await tester.enterText(find.byType(TextField), temp.path);
    final start = find.text('Start install');
    await tester.ensureVisible(start);
    await tester.tap(start);
    await _pumpFrames(tester);

    expect(find.text('Administrator rights not granted'), findsOneWidget);
    await tester.tap(find.text('Retry elevation'));
    await _pumpFrames(tester);
    // 重试再次被拒 → 对话框再次出现，且仍未调用引擎
    expect(elevationCalls, 2);
    expect(find.text('Administrator rights not granted'), findsOneWidget);
    expect(engine.options, isNull);
    await tester.tap(find.text('Go back'));
    await _pumpFrames(tester);
    expect(find.text('Administrator rights not granted'), findsNothing);
    expect(engine.options, isNull);
    expect(find.text('Start install'), findsOneWidget);
  });

  testWidgets(
    'INS-8: denied fresh all-users install in system dir moves to user dir',
    (tester) async {
      final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
      final inspector = _FakeTargetInspector();
      await _pumpShell(
        tester,
        installedInfoReader: () async => null,
        elevationRequester:
            ({required autoStart, required autoUninstall}) async => null,
        engineFactory: () => engine,
        targetInspector: inspector,
        existingAppChecker: (_) => false,
        protectedSessionValidator: () {},
      );

      await _openOptions(tester);
      // 勾选全用户后目录自动切到 C:\Program Files\AuraDSP（系统目录）；
      // 假探针报可写，提权被拒后选降级继续。
      await tester.tap(
        find.text('Install for all users (requires administrator)'),
      );
      await tester.pump();
      final start = find.text('Start install');
      await tester.ensureVisible(start);
      await tester.tap(start);
      await _pumpFrames(tester);
      expect(find.text('Administrator rights not granted'), findsOneWidget);
      await tester.tap(find.text('Continue anyway'));
      await _pumpFrames(tester);

      // 范围降为当前用户后，目录必须同步离开系统目录，
      // 不得用 HKCU 范围装进 Program Files。
      expect(engine.options, isNotNull);
      expect(engine.options!.allUsers, isFalse);
      expect(engine.options!.installDir, defaultInstallDir(false));
      expect(engine.skipPrivilegedSteps, isTrue);
    },
  );

  testWidgets('INS-8: denied existing all-users install flips scope', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('auradsp-flow-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final target = '${temp.path}\\AuraDSP';
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    final inspector = _FakeTargetInspector();
    await _pumpShell(
      tester,
      installedInfoReader: () async => InstalledInfo(
        fullVersion: '0.1.0.1',
        installDir: target,
        allUsers: true,
      ),
      elevationRequester:
          ({required autoStart, required autoUninstall}) async => null,
      engineFactory: () => engine,
      targetInspector: inspector,
      protectedSessionValidator: () {},
    );

    await _openOptions(tester);
    final start = find.text('Start install');
    await tester.ensureVisible(start);
    await tester.tap(start);
    await _pumpFrames(tester);
    expect(find.text('Administrator rights not granted'), findsOneWidget);
    await tester.tap(find.text('Continue anyway'));
    await _pumpFrames(tester);

    // 已有安装目录不动，但范围必须与降级执行一致地翻为
    // 当前用户，不得以 allUsers=true 调引擎留下不一致清单。
    expect(engine.options, isNotNull);
    expect(engine.options!.allUsers, isFalse);
    expect(engine.options!.installDir, target);
    expect(engine.skipPrivilegedSteps, isTrue);
  });

  testWidgets('corrupt elevated resume fails closed before auto install', (
    tester,
  ) async {
    final session = Directory.systemTemp.createTempSync('auradsp-resume-');
    addTearDown(() => session.deleteSync(recursive: true));
    final resume = File('${session.path}\\resume_options.json')
      ..writeAsStringSync('{broken');
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    var readerCalls = 0;
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse([
        '--session-dir',
        '',
        '--resume-options',
        resume.path,
        '--elevated',
        '--auto-start',
      ]),
      installedInfoReader: () async {
        readerCalls++;
        return null;
      },
      engineFactory: () => engine,
      protectedSessionValidator: () {},
      exitHandler: exits.add,
    );

    expect(readerCalls, 0);
    expect(engine.options, isNull);
    // 交互提权续跑（无 --silent）显示错误页，不静默退出。
    expect(exits, isEmpty);
    expect(find.text('Something went wrong'), findsOneWidget);
  });

  testWidgets('silent corrupt elevated resume exits 1 without error page', (
    tester,
  ) async {
    final session = Directory.systemTemp.createTempSync('auradsp-resume-');
    addTearDown(() => session.deleteSync(recursive: true));
    final resume = File('${session.path}\\resume_options.json')
      ..writeAsStringSync('{broken');
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    var readerCalls = 0;
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse([
        '--session-dir',
        '',
        '--resume-options',
        resume.path,
        '--elevated',
        '--auto-start',
        '--silent',
      ]),
      installedInfoReader: () async {
        readerCalls++;
        return null;
      },
      engineFactory: () => engine,
      protectedSessionValidator: () {},
      exitHandler: exits.add,
    );

    expect(readerCalls, 0);
    expect(engine.options, isNull);
    expect(exits, [kExitFailure]);
    expect(find.text('Something went wrong'), findsNothing);
  });

  testWidgets('elevated auto-start without resume state fails closed', (
    tester,
  ) async {
    // INS-1：提权重启却没有 --resume-options 时，向导绝不能保持
    // 默认选项（默认目录 + asio/vaio=true）被 autoStart 直接装走。
    // 引导壳已在源头拦截缺文件，此处为向导侧第二道门。
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    var readerCalls = 0;
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse(const [
        '--elevated',
        '--auto-start',
        '--session-dir',
        '',
      ]),
      installedInfoReader: () async {
        readerCalls++;
        return null;
      },
      engineFactory: () => engine,
      protectedSessionValidator: () {},
      exitHandler: exits.add,
    );

    expect(readerCalls, 0);
    expect(engine.options, isNull);
    expect(exits, isEmpty);
    expect(find.text('Something went wrong'), findsOneWidget);
  });

  testWidgets('elevated auto-start install shows finish page instead of exiting', (
    tester,
  ) async {
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse(['--auto-start', '--session-dir', '']),
      installedInfoReader: () async => null,
      elevated: true,
      engineFactory: () => engine,
      exitHandler: exits.add,
    );

    expect(engine.options, isNotNull);
    expect(exits, isEmpty);
    expect(find.text('Installation complete'), findsOneWidget);
  });

  testWidgets('elevated auto-uninstall shows finish page instead of exiting', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('auradsp-uninstall-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final setupExe = '${temp.path}\\uninstall.exe';
    File(setupExe).writeAsStringSync('setup');
    File('${temp.path}\\install_manifest.json')
        .writeAsStringSync(_manifest(temp.path).encode());
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse([
        '--auto-uninstall',
        '--mode',
        'uninstall',
        '--setup-exe',
        setupExe,
        '--session-dir',
        temp.path,
      ]),
      elevated: true,
      engineFactory: () => engine,
      exitHandler: exits.add,
    );

    expect(exits, isEmpty);
    expect(find.text('Uninstall complete'), findsOneWidget);
  });

  testWidgets('interactive auto-start target access error shows error page', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('auradsp-flow-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final inspector = _FakeTargetInspector()
      ..writeError = const FileSystemException(
        'denied',
        'probe',
        OSError('denied', 5),
      );
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse(['--auto-start', '--session-dir', '']),
      installedInfoReader: () async => null,
      elevated: true,
      engineFactory: () => engine,
      targetInspector: inspector,
      exitHandler: exits.add,
    );

    expect(engine.options, isNull);
    expect(exits, isEmpty);
    expect(find.text('Something went wrong'), findsOneWidget);
    expect(find.textContaining(defaultInstallDir(false)), findsOneWidget);
  });

  testWidgets('elevation exception clears waiting state and shows error', (
    tester,
  ) async {
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    await _pumpShell(
      tester,
      installedInfoReader: () async => null,
      elevationRequester: ({required autoStart, required autoUninstall}) async {
        throw StateError('elevate exploded');
      },
      engineFactory: () => engine,
    );

    await _openOptions(tester);
    final start = find.text('Start install');
    await tester.ensureVisible(start);
    await tester.tap(start);
    await _pumpFrames(tester);

    expect(engine.options, isNull);
    expect(find.text('Something went wrong'), findsOneWidget);
    expect(find.textContaining('elevate exploded'), findsOneWidget);
    expect(
      find.textContaining('Waiting for Windows administrator approval'),
      findsNothing,
    );
  });

  testWidgets(
    'overwrite probes read/write before UAC and reports denied access',
    (tester) async {
      final temp = Directory.systemTemp.createTempSync('auradsp-flow-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final target = '${temp.path}\\AuraDSP';
      final inspector = _FakeTargetInspector()
        ..writeError = const FileSystemException(
          'denied',
          'probe',
          OSError('denied', 5),
        );
      final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
      var elevationCalls = 0;
      await _pumpShell(
        tester,
        installedInfoReader: () async => InstalledInfo(
          fullVersion: '0.1.0.1',
          installDir: target,
          allUsers: true,
        ),
        elevationRequester:
            ({required autoStart, required autoUninstall}) async {
              elevationCalls++;
              return null;
            },
        engineFactory: () => engine,
        targetInspector: inspector,
      );

      await _openOptions(tester);
      final start = find.text('Start install');
      await tester.ensureVisible(start);
      await tester.tap(start);
      await _pumpFrames(tester);

      expect(elevationCalls, 1);
      // INS-5：拒绝后先弹确认框，此时只探过一轮、尚未报错页；
      // 点 Continue 后才走降级复探（第二轮），探针仍拒绝 → 错误页。
      expect(find.text('Administrator rights not granted'), findsOneWidget);
      expect(
        inspector.operations.where((op) => op.startsWith('list:')),
        hasLength(1),
      );
      await tester.tap(find.text('Continue anyway'));
      await _pumpFrames(tester);
      expect(
        inspector.operations.where((op) => op.startsWith('list:')),
        hasLength(2),
      );
      expect(
        inspector.operations.where((op) => op.startsWith('read:')),
        hasLength(2),
      );
      expect(
        inspector.operations.where((op) => op.startsWith('write:')),
        hasLength(2),
      );
      expect(engine.options, isNull);
      expect(find.text('Something went wrong'), findsOneWidget);
      expect(find.textContaining(target), findsOneWidget);
    },
  );

  testWidgets('uninstall elevation exception clears waiting state', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('auradsp-uninstall-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final setupExe = '${temp.path}\\uninstall.exe';
    File(setupExe).writeAsStringSync('setup');
    File('${temp.path}\\install_manifest.json')
        .writeAsStringSync(_manifest(temp.path).encode());
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    await _pumpShell(
      tester,
      args: SetupArgs.parse([
        '--mode',
        'uninstall',
        '--setup-exe',
        setupExe,
        '--session-dir',
        temp.path,
      ]),
      elevationRequester: ({required autoStart, required autoUninstall}) async {
        throw StateError('uninstall elevation exploded');
      },
      engineFactory: () => engine,
    );

    await tester.tap(find.text('Uninstall'));
    await _pumpFrames(tester);
    expect(find.text('Something went wrong'), findsOneWidget);
    expect(find.textContaining('uninstall elevation exploded'), findsOneWidget);
    expect(
      find.textContaining('Waiting for Windows administrator approval'),
      findsNothing,
    );
  });

  testWidgets('uninstall engine exception clears running state', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('auradsp-uninstall-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final setupExe = '${temp.path}\\uninstall.exe';
    File(setupExe).writeAsStringSync('setup');
    File('${temp.path}\\install_manifest.json')
        .writeAsStringSync(_manifest(temp.path).encode());
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard)
      ..uninstallError = StateError('uninstall engine exploded');
    await _pumpShell(
      tester,
      args: SetupArgs.parse([
        '--mode',
        'uninstall',
        '--setup-exe',
        setupExe,
        '--session-dir',
        temp.path,
      ]),
      elevated: true,
      engineFactory: () => engine,
    );

    await tester.tap(find.text('Uninstall'));
    await _pumpFrames(tester);
    expect(find.text('Something went wrong'), findsOneWidget);
    expect(find.textContaining('uninstall engine exploded'), findsOneWidget);
  });

  testWidgets('silent install exits 0 on success', (tester) async {
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse(['--silent', '--session-dir', '']),
      installedInfoReader: () async => null,
      elevated: true,
      engineFactory: () => engine,
      exitHandler: exits.add,
    );

    expect(engine.options, isNotNull);
    expect(exits, [kExitSuccess]);
  });

  testWidgets('silent install exits 2 on degraded result', (tester) async {
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard)
      ..installResult = const EngineResult(
        ok: true,
        degradedReasons: ['privileged-steps-skipped'],
      );
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse(['--silent', '--session-dir', '']),
      installedInfoReader: () async => null,
      elevated: true,
      engineFactory: () => engine,
      exitHandler: exits.add,
    );

    expect(exits, [kExitDegraded]);
  });

  testWidgets('silent install exits 3 on reboot required', (tester) async {
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard)
      ..installResult = const EngineResult(ok: true, rebootRequired: true);
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse(['--silent', '--session-dir', '']),
      installedInfoReader: () async => null,
      elevated: true,
      engineFactory: () => engine,
      exitHandler: exits.add,
    );

    expect(exits, [kExitRebootRequired]);
  });

  testWidgets('silent install exits 1 on failure', (tester) async {
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard)
      ..installResult = const EngineResult(ok: false, error: 'boom');
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse(['--silent', '--session-dir', '']),
      installedInfoReader: () async => null,
      elevated: true,
      engineFactory: () => engine,
      exitHandler: exits.add,
    );

    expect(exits, [kExitFailure]);
  });

  testWidgets('silent elevation success propagates child exit code', (
    tester,
  ) async {
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse(['--silent', '--session-dir', '']),
      installedInfoReader: () async => null,
      elevationRequester:
          ({required autoStart, required autoUninstall}) async =>
              kExitRebootRequired,
      engineFactory: () => engine,
      exitHandler: exits.add,
    );

    expect(engine.options, isNull);
    expect(exits, [kExitRebootRequired]);
  });

  testWidgets('silent elevation denied with inaccessible target exits 4', (
    tester,
  ) async {
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    final inspector = _FakeTargetInspector()
      ..writeError = const FileSystemException(
        'denied',
        'probe',
        OSError('denied', 5),
      );
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse(['--silent', '--session-dir', '']),
      installedInfoReader: () async => null,
      elevationRequester:
          ({required autoStart, required autoUninstall}) async => null,
      engineFactory: () => engine,
      targetInspector: inspector,
      exitHandler: exits.add,
    );

    expect(engine.options, isNull);
    expect(exits, [kExitElevationRequired]);
  });

  testWidgets('silent elevation exception exits 1', (tester) async {
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse(['--silent', '--session-dir', '']),
      installedInfoReader: () async => null,
      elevationRequester: ({required autoStart, required autoUninstall}) async {
        throw StateError('elevate exploded');
      },
      engineFactory: () => engine,
      exitHandler: exits.add,
    );

    expect(engine.options, isNull);
    expect(exits, [kExitFailure]);
    expect(find.text('Something went wrong'), findsNothing);
  });

  testWidgets('silent uninstall exits 1 when manifest is missing', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('auradsp-uninstall-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard);
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse([
        '--mode',
        'uninstall',
        '--silent',
        '--setup-exe',
        '${temp.path}\\uninstall.exe',
        '--session-dir',
        '',
      ]),
      engineFactory: () => engine,
      exitHandler: exits.add,
    );

    expect(exits, [kExitFailure]);
  });

  testWidgets('silent uninstall exits 2 on degraded result', (tester) async {
    final temp = Directory.systemTemp.createTempSync('auradsp-uninstall-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final setupExe = '${temp.path}\\uninstall.exe';
    File(setupExe).writeAsStringSync('setup');
    File('${temp.path}\\install_manifest.json')
        .writeAsStringSync(_manifest(temp.path).encode());
    final engine = _FakeEngine(args: SetupArgs.parse([]), wizard: _wizard)
      ..uninstallResult = const EngineResult(
        ok: true,
        degradedReasons: ['vaio-manual-remedy-pending'],
      );
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse([
        '--mode',
        'uninstall',
        '--silent',
        '--setup-exe',
        setupExe,
        '--session-dir',
        '',
      ]),
      elevated: true,
      engineFactory: () => engine,
      exitHandler: exits.add,
    );

    expect(exits, [kExitDegraded]);
  });

  testWidgets('silent elevation never shows the awaiting-UAC overlay', (
    tester,
  ) async {
    final completer = Completer<int?>();
    final exits = <int>[];
    await _pumpShell(
      tester,
      args: SetupArgs.parse(['--silent', '--session-dir', '']),
      installedInfoReader: () async => null,
      elevationRequester:
          ({required autoStart, required autoUninstall}) => completer.future,
      exitHandler: exits.add,
    );

    expect(
      find.text(
        'Waiting for Windows administrator approval... '
        'Please click Yes in the UAC prompt.',
      ),
      findsNothing,
      reason: '静默模式无窗口，不得渲染等待授权遮罩',
    );
    expect(exits, isEmpty);
    completer.complete(kExitElevationRequired);
    await _pumpFrames(tester);
    expect(exits, [kExitElevationRequired]);
  });
}
