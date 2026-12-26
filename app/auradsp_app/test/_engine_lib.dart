// _engine_lib.dart — RV27-D-01：worker 集成测试共享的引擎/桥库查找。
//
// 此前三份 worker 测试各复制一份只认 Windows .dll 的查找，CI J6
// （Linux，只下 .so 到 core/desktop/linux/out/Release）17 个用例全
// skip 且文件计 PASS，覆盖是假的；skip 也不看
// AURADSP_REQUIRE_ENGINE_LIB。本 helper 统一：
// - 按平台认引擎库名（Windows .dll / Linux .so / macOS .dylib），
//   候选含 CI 产物落点与本机构建落点（cwd 为 app 目录或仓库根）；
// - AURADSP_ENGINE_LIB 环境变量可显式指定引擎库路径（本机/CI）；
// - REQUIRE 口径与 eq_response_ui_test 一致：
//   AURADSP_REQUIRE_ENGINE_LIB=1 或 AURADSP_CI=1 时引擎缺失判红，
//   不得 skip 假绿。桥 DLL 为 Windows 专属：vaio/vm 两桥不依赖
//   ASIO SDK，CI J5b ci_check 构建上传、J6b 下载并设
//   AURADSP_REQUIRE_BRIDGE_LIB=1 使缺失判红、桥用例真执行
//   （RV27-D-01）；ASIO 桥依赖 Steinberg SDK（CI 无）单独豁免，
//   缺失明示 skip，只有 AURADSP_REQUIRE_ASIO_BRIDGE_LIB=1
//   （本机有 SDK 时）才判红——豁免不得扩大到 vaio/vm。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// CI 带库环境开关：为真时引擎库缺失必须判红而非 skip。
bool get requireEngineLib =>
    Platform.environment['AURADSP_REQUIRE_ENGINE_LIB'] == '1' ||
    Platform.environment['AURADSP_CI'] == '1';

/// 桥库强制开关（CI J6b 开启）；默认关，桥用例明示 skip。
bool get requireBridgeLib =>
    Platform.environment['AURADSP_REQUIRE_BRIDGE_LIB'] == '1';

/// ASIO 桥单独强制开关：其构建需 Steinberg SDK，CI 无此产物，
/// 不随 REQUIRE_BRIDGE 一起判红；本机有 SDK 时可显式开启。
bool get requireAsioBridgeLib =>
    Platform.environment['AURADSP_REQUIRE_ASIO_BRIDGE_LIB'] == '1';

bool _isAsioBridge(String name) =>
    name.contains('asio') || name.contains('auraio');

String get _engineLibName {
  if (Platform.isWindows) return 'auradsp_engine.dll';
  if (Platform.isMacOS) return 'libauradsp_engine.dylib';
  return 'libauradsp_engine.so';
}

String get _engineOutDir {
  if (Platform.isWindows) return 'core/desktop/windows/out/Release';
  if (Platform.isMacOS) return 'core/desktop/macos/out/Release';
  return 'core/desktop/linux/out/Release';
}

/// 查找引擎动态库；找不到返回 null。
/// 候选相对 cwd：app 目录（../../ = 仓库根，flutter test 口径）、
/// 仓库根、app 上级。AURADSP_ENGINE_LIB 显式指定优先。
String? findEngineLib() {
  final override = Platform.environment['AURADSP_ENGINE_LIB'];
  if (override != null && override.isNotEmpty) {
    final f = File(override);
    return f.existsSync() ? f.absolute.path : null;
  }
  final rel = '$_engineOutDir/$_engineLibName';
  final candidates = <String>[
    '../../$rel',
    rel,
    '../$rel',
    // 本机 Linux 构建树落点（test/build 约定外仅作兜底候选）。
    '../../test/$_engineLibName',
  ];
  for (final c in candidates) {
    final f = File(c);
    if (f.existsSync()) return f.absolute.path;
  }
  return null;
}

/// 查找桥 DLL（Windows 专属）；找不到返回 null。
String? findBridgeDll(String name) {
  final candidates = <String>[
    '../../core/desktop/windows-drivers/out/Release/$name',
    '../../test/binaries/windows/$name',
    '../../dist/AuraDSP-Windows-x64/$name',
    'build/windows/x64/runner/Release/$name',
    'core/desktop/windows-drivers/out/Release/$name',
  ];
  for (final c in candidates) {
    final f = File(c);
    if (f.existsSync()) return f.absolute.path;
  }
  return null;
}

/// 引擎缺失处置：REQUIRE 环境判红（fail 抛错），否则明示 skip 并
/// 返回 null，调用方判空 return。有库时返回路径。
String? engineLibOrSkip(String? enginePath) {
  if (enginePath != null) return enginePath;
  if (requireEngineLib) {
    fail(
      'AURADSP_REQUIRE_ENGINE_LIB=1 但引擎库未找到'
      '（期望 $_engineOutDir/$_engineLibName 或 AURADSP_ENGINE_LIB）',
    );
  }
  markTestSkipped(
    'engine lib not built '
    '(CI 带库环境请设 AURADSP_REQUIRE_ENGINE_LIB=1 使缺失判红)',
  );
  return null;
}

/// 桥 DLL 缺失处置：REQUIRE_BRIDGE 环境判红（ASIO 桥看单独
/// 开关，见上），否则明示 skip（桥为 Windows 专属，Linux CI
/// 无产物属预期，但不得假装覆盖）。
String? bridgeDllOrSkip(String? bridgePath, String name) {
  if (bridgePath != null) return bridgePath;
  if (_isAsioBridge(name)) {
    if (requireAsioBridgeLib) {
      fail('AURADSP_REQUIRE_ASIO_BRIDGE_LIB=1 但桥 DLL 未找到: $name');
    }
    markTestSkipped(
      'bridge dll not built: $name '
      '(ASIO 桥需 Steinberg SDK，CI 无产物明示 skip；'
      '本机强制设 AURADSP_REQUIRE_ASIO_BRIDGE_LIB=1)',
    );
    return null;
  }
  if (requireBridgeLib) {
    fail('AURADSP_REQUIRE_BRIDGE_LIB=1 但桥 DLL 未找到: $name');
  }
  markTestSkipped(
    'bridge dll not built: $name '
    '(Windows 专属；CI J6b 设 AURADSP_REQUIRE_BRIDGE_LIB=1 使缺失判红)',
  );
  return null;
}
