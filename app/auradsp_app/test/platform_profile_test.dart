import 'dart:io';

import 'package:auradsp_app/core/io/builtin_dirs.dart';
import 'package:auradsp_app/core/io/resource_locator.dart';
import 'package:auradsp_app/core/selection/resource_library.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:auradsp_app/platform/storage/app_storage_android.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    PlatformProfile.configureStorageDirs();
    BuiltinDirs.resetCacheForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel(AndroidAppStorage.channelName),
      null,
    );
  });

  test('PlatformProfile exposes consistent desktop/mobile/android predicates', () {
    expect(PlatformProfile.isDesktop,
        PlatformProfile.isWindows || PlatformProfile.isLinux || PlatformProfile.isMacOS);
    expect(PlatformProfile.isMobile, PlatformProfile.isAndroid || Platform.isIOS);
    expect(PlatformProfile.isDesktop && PlatformProfile.isMobile, isFalse);
  });

  test('PlatformProfile storage override overrides configDir and dataDir cleanly', () {
    final baseConfig = PlatformProfile.configDir;
    PlatformProfile.configureStorageDirs(
      configDir: '/data/user/0/com.auradsp.auradsp_app/files/auradsp',
      dataDir: '/data/user/0/com.auradsp.auradsp_app/files/auradsp_data',
      builtinResourcesDir:
          '/data/user/0/com.auradsp.auradsp_app/files/auradsp_resources',
    );
    expect(PlatformProfile.configDir,
        '/data/user/0/com.auradsp.auradsp_app/files/auradsp');
    expect(PlatformProfile.dataDir,
        '/data/user/0/com.auradsp.auradsp_app/files/auradsp_data');
    expect(PlatformProfile.builtinResourcesDirOverride,
        '/data/user/0/com.auradsp.auradsp_app/files/auradsp_resources');

    PlatformProfile.configureStorageDirs();
    expect(PlatformProfile.configDir, baseConfig);
    expect(PlatformProfile.builtinResourcesDirOverride, isNull);
  });

  test('portableStorageDir 只在便携标记在位时返回包内 portable_data', () {
    final sep = Platform.pathSeparator;
    final exeDir = '${sep}opt${sep}AuraDSP-Windows-x64';
    expect(
      PlatformProfile.portableStorageDir(exeDir: exeDir, flagPresent: false),
      isNull,
    );
    expect(
      PlatformProfile.portableStorageDir(exeDir: exeDir, flagPresent: true),
      '$exeDir${sep}portable_data',
    );
  });

  test('AndroidAppStorage decodes filesDir from com.auradsp/storage channel', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel(AndroidAppStorage.channelName),
      (call) async {
        expect(call.method, 'getStoragePaths');
        return <String, String>{
          'filesDir': '/data/user/0/com.auradsp.auradsp_app/files',
          'cacheDir': '/data/user/0/com.auradsp.auradsp_app/cache',
        };
      },
    );

    final storage = AndroidAppStorage();
    await storage.init();
    final sep = Platform.pathSeparator;
    expect(storage.configBaseDir,
        '/data/user/0/com.auradsp.auradsp_app/files${sep}auradsp');
    expect(storage.dataBaseDir,
        '/data/user/0/com.auradsp.auradsp_app/files${sep}auradsp');
    expect(storage.builtinResourcesDir,
        '/data/user/0/com.auradsp.auradsp_app/files${sep}auradsp_resources');
  });

  test('AndroidAppStorage tolerates missing channel cleanly', () async {
    final storage = AndroidAppStorage();
    await storage.init();
    expect(storage.configBaseDir, isNull);
    expect(storage.dataBaseDir, isNull);
    expect(storage.builtinResourcesDir, isNull);
  });

  test('APP3-01 library candidates are anchored to the executable dir', () {
    final sep = Platform.pathSeparator;
    final exeDir = '${sep}opt${sep}auradsp';
    final prod = PlatformProfile.anchoredLibraryCandidates(
      executableDir: exeDir,
      installedRelative: const ['libx.so', 'lib/libx.so', 'engine/libx.so'],
      devRelative: const ['build/libx.so'],
      includeDevCandidates: false,
    );
    expect(prod, [
      '$exeDir${sep}libx.so',
      '$exeDir${sep}lib${sep}libx.so',
      '$exeDir${sep}engine${sep}libx.so',
    ]);
    final dev = PlatformProfile.anchoredLibraryCandidates(
      executableDir: exeDir,
      installedRelative: const ['libx.so'],
      devRelative: const ['build/libx.so'],
      includeDevCandidates: true,
      devBaseDir: '${sep}repo',
    );
    expect(dev.last, '${sep}repo${sep}build${sep}libx.so');
    // 生产候选不得含裸名或 CWD 相对路径。
    for (final c in PlatformProfile.engineLibraryCandidates) {
      if (Platform.isAndroid) continue;
      expect(c.startsWith(sep) || RegExp(r'^[A-Za-z]:').hasMatch(c), isTrue,
          reason: c);
    }
  });

  test('Linux projectM bridge candidates include bundle lib/auradsp_projectm_bridge.so',
      () {
    final c = PlatformProfile.linuxProjectMBridgeInstalledCandidates;
    expect(c.first, 'lib/auradsp_projectm_bridge.so');
    expect(c, contains('lib/libauradsp_projectm_bridge.so'));
    expect(c, contains('engine/auradsp_projectm_bridge.so'));
  });

  test('资源库 specFor 复用 ResourceLocator 的非标准目录回退', () {
    final tmp = Directory.systemTemp.createTempSync('auradsp_lib_fallback_');
    try {
      final ddc = Directory('${tmp.path}${Platform.pathSeparator}ddc')
        ..createSync(recursive: true);
      final resourcesDdc = Directory(
        '${tmp.path}${Platform.pathSeparator}resources'
        '${Platform.pathSeparator}ddc',
      )..createSync(recursive: true);
      PlatformProfile.configureStorageDirs(builtinResourcesDir: tmp.path);
      BuiltinDirs.resetCacheForTesting();

      final spec = ResourceLibrary.specFor(
        kind: 'ddc',
        extensions: const ['.vdc'],
      );
      expect(spec.builtinDir, isNull); // 没有 builtin_dirs.json 登记
      expect(spec.fallbackDirs, containsAll([ddc.path, resourcesDdc.path]));
      expect(ResourceLibrary.readonlyDirs(spec), contains(ddc.path));
      expect(ResourceLibrary.readonlyDirs(spec), contains(resourcesDdc.path));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('BuiltinDirs and ResourceLocator safely handle injected builtinResourcesDir', () {
    final tmp = Directory.systemTemp.createTempSync('auradsp_b1_t3_');
    try {
      final sep = Platform.pathSeparator;
      final resRoot = Directory('${tmp.path}${sep}auradsp_resources')
        ..createSync(recursive: true);
      final convolverDir =
          Directory('${tmp.path}${sep}auradsp_resources${sep}convolver')
            ..createSync(recursive: true);
      PlatformProfile.configureStorageDirs(builtinResourcesDir: resRoot.path);
      BuiltinDirs.resetCacheForTesting();

      // Absent builtin_dirs.json yields empty registry without throwing.
      expect(BuiltinDirs.load().byKind, isEmpty);
      final candidates = ResourceLocator.candidateDirs('convolver');
      expect(candidates, contains(convolverDir.path));
      expect(ResourceLocator.firstExistingDirectory(candidates), convolverDir.path);
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });
}
