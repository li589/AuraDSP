/// Win32 系统集成层（设计 §5）：注册表、电量提权检查、ShellExecute、
/// ASIO 驱动 DLL 的 DllRegisterServer FFI、进程守卫（tasklist/taskkill）。
///
/// 注册表/令牌/ShellExecute 用 package:win32 的生成绑定（已按其
/// 5.15 源码核对签名）；其余走 dart:ffi 直调，避免未核实 API。
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';

const int kHkeyCurrentUser = 0x80000001;
const int kHkeyLocalMachine = 0x80000002;
const int _regSz = 1;
const int _regDword = 4;
const int _keyWrite = 0x20006;
const int _tokenQuery = 0x0008;
const int _tokenElevation = 20;

/// 当前进程是否已提权（管理员）。
bool isElevated() {
  final token = calloc<IntPtr>();
  final elevation = calloc<Uint32>();
  final len = calloc<Uint32>();
  try {
    if (OpenProcessToken(GetCurrentProcess(), _tokenQuery, token) == 0) {
      return false;
    }
    final ok = GetTokenInformation(
      token.value,
      _tokenElevation,
      elevation,
      4,
      len,
    );
    return ok != 0 && elevation.value != 0;
  } finally {
    calloc.free(token);
    calloc.free(elevation);
    calloc.free(len);
  }
}

/// 由 bootstrapper 创建的保护目录在句柄上的真实安全属性。
/// 测试夹具可构造不同的 SDDL/reparse/finalPath，生产只由下面的
/// [inspectProtectedDirectory] 返回 Win32 查询结果。
class ProtectedDirectoryAttributes {
  const ProtectedDirectoryAttributes({
    required this.finalPath,
    required this.securityDescriptor,
    this.isDirectory = true,
    this.isReparsePoint = false,
  });

  final String finalPath;
  final String securityDescriptor;
  final bool isDirectory;
  final bool isReparsePoint;
}

typedef ProtectedDirectoryInspector = ProtectedDirectoryAttributes Function(
  String path,
);

/// SDDL 是序列化格式：同一份 ACL 在不同 Windows 版本上可能写成 FA 或
/// 0x1f01ff、OICI 或 OICIID、SY/BA 或原始 SID。精确字符串比较会在真机上
/// 误判为 untrusted。这里按语义解析：owner 必须是 SYSTEM / Administrators，
/// DACL 必须受保护（P）、恰好两条 FILE_ALL_ACCESS 允许 ACE 分别给
/// SYSTEM 与 Administrators，且不含任何额外/继承 ACE。
bool _isTrustedSecurityId(String sid) {
  final v = sid.trim().toUpperCase();
  return v == 'SY' ||
      v == 'S-1-5-18' ||
      v == 'BA' ||
      v == 'S-1-5-32-544';
}

bool _isSystemSid(String sid) {
  final v = sid.trim().toUpperCase();
  return v == 'SY' || v == 'S-1-5-18';
}

bool _isAdminSid(String sid) {
  final v = sid.trim().toUpperCase();
  return v == 'BA' || v == 'S-1-5-32-544';
}

bool _isFullAccess(String rights) {
  final r = rights.trim().toUpperCase();
  if (r == 'FA') return true;
  final digits = r.startsWith('0X') ? r.substring(2) : r;
  return int.tryParse(digits, radix: 16) == 0x1F01FF;
}

bool _isAllowedInheritanceFlags(String flags) {
  final value = flags.trim().toUpperCase();
  var i = 0;
  while (i < value.length) {
    if (value.startsWith('OI', i) ||
        value.startsWith('CI', i) ||
        value.startsWith('ID', i)) {
      i += 2;
      continue;
    }
    return false;
  }
  return true;
}

bool _hasTrustedProtectedAcl(String sddl) {
  final dIndex = sddl.indexOf('D:');
  if (dIndex < 0) return false;
  final owner = sddl.substring(sddl.indexOf('O:') + 2, dIndex);
  if (!_isTrustedSecurityId(owner)) return false;

  var dacl = sddl.substring(dIndex + 2);
  final sIndex = dacl.indexOf('S:');
  if (sIndex >= 0) dacl = dacl.substring(0, sIndex);
  if (!dacl.startsWith('P')) return false; // protected DACL
  dacl = dacl.substring(1);
  while (dacl.startsWith('AI') || dacl.startsWith('AR')) {
    dacl = dacl.substring(2);
  }
  // No content outside the ACEs is permitted.
  if (dacl.replaceAll(RegExp(r'\([^)]*\)'), '').trim().isNotEmpty) return false;

  final aceMatches = RegExp(r'\(([^)]*)\)').allMatches(dacl);
  if (aceMatches.length != 2) return false;
  var sawSystem = false;
  var sawAdmin = false;
  for (final match in aceMatches) {
    final fields = match.group(1)!.split(';');
    if (fields.length < 6) return false;
    if (fields[0].trim().toUpperCase() != 'A') return false;
    if (!_isAllowedInheritanceFlags(fields[1])) return false;
    if (!_isFullAccess(fields[2])) return false;
    if (fields[3].trim().isNotEmpty || fields[4].trim().isNotEmpty) return false;
    final trustee = fields[5].trim().toUpperCase();
    if (_isSystemSid(trustee)) {
      sawSystem = true;
    } else if (_isAdminSid(trustee)) {
      sawAdmin = true;
    } else {
      return false;
    }
  }
  return sawSystem && sawAdmin;
}

bool hasProtectedDirectorySecurity(ProtectedDirectoryAttributes value) {
  return value.isDirectory &&
      !value.isReparsePoint &&
      _hasTrustedProtectedAcl(value.securityDescriptor);
}

final _kernel32 = DynamicLibrary.open('kernel32.dll');
final _advapi32 = DynamicLibrary.open('advapi32.dll');
final _getFileInformationByHandleEx = _kernel32.lookupFunction<
    Int32 Function(IntPtr, Int32, Pointer<Void>, Uint32),
    int Function(int, int, Pointer<Void>, int)>('GetFileInformationByHandleEx');
final _getSecurityInfo = _advapi32.lookupFunction<
    Uint32 Function(
      IntPtr,
      Uint32,
      Uint32,
      Pointer<Pointer<Void>>,
      Pointer<Pointer<Void>>,
      Pointer<Pointer<Void>>,
      Pointer<Pointer<Void>>,
      Pointer<Pointer<Void>>,
    ),
    int Function(
      int,
      int,
      int,
      Pointer<Pointer<Void>>,
      Pointer<Pointer<Void>>,
      Pointer<Pointer<Void>>,
      Pointer<Pointer<Void>>,
      Pointer<Pointer<Void>>,
    )>('GetSecurityInfo');
final _securityDescriptorToSddl = _advapi32.lookupFunction<
    Int32 Function(
      Pointer<Void>,
      Uint32,
      Uint32,
      Pointer<Pointer<Utf16>>,
      Pointer<Uint32>,
    ),
    int Function(
      Pointer<Void>,
      int,
      int,
      Pointer<Pointer<Utf16>>,
      Pointer<Uint32>,
    )>('ConvertSecurityDescriptorToStringSecurityDescriptorW');

/// 以 OPEN_REPARSE_POINT 打开最终目录，并在同一句柄上读取属性、owner/DACL
/// 与最终 DOS 路径。任何查询失败都抛出，调用方必须失败关闭。
ProtectedDirectoryAttributes inspectProtectedDirectory(String path) {
  const readControl = 0x00020000;
  const fileReadAttributes = 0x00000080;
  const fileAttributeTagInfo = 9;
  const ownerSecurityInformation = 0x00000001;
  const daclSecurityInformation = 0x00000004;
  final nativePath = path.toNativeUtf16();
  final tag = calloc<Uint32>(2);
  final sd = calloc<Pointer<Void>>();
  final sddl = calloc<Pointer<Utf16>>();
  final finalBuffer = calloc<Uint16>(32768);
  var handle = INVALID_HANDLE_VALUE;
  try {
    handle = CreateFile(
      nativePath,
      readControl | fileReadAttributes,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
      nullptr,
      OPEN_EXISTING,
      FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT,
      0,
    );
    if (handle == INVALID_HANDLE_VALUE) {
      throw StateError('cannot open protected directory: $path');
    }
    if (_getFileInformationByHandleEx(
          handle,
          fileAttributeTagInfo,
          tag.cast(),
          8,
        ) ==
        0) {
      throw StateError('cannot inspect protected directory attributes');
    }
    final attributes = tag[0];
    if (_getSecurityInfo(
          handle,
          1, // SE_FILE_OBJECT
          ownerSecurityInformation | daclSecurityInformation,
          nullptr,
          nullptr,
          nullptr,
          nullptr,
          sd,
        ) !=
        0) {
      throw StateError('cannot inspect protected directory security');
    }
    if (_securityDescriptorToSddl(
          sd.value,
          1, // SDDL_REVISION_1
          ownerSecurityInformation | daclSecurityInformation,
          sddl,
          nullptr,
        ) ==
        0) {
      throw StateError('cannot decode protected directory security');
    }
    final length = GetFinalPathNameByHandle(
      handle,
      finalBuffer.cast(),
      32768,
      0,
    );
    if (length == 0 || length >= 32768) {
      throw StateError('cannot resolve protected directory final path');
    }
    var finalPath = finalBuffer.cast<Utf16>().toDartString(length: length);
    if (!finalPath.startsWith(r'\\?\')) {
      throw StateError('unsupported protected directory final path');
    }
    finalPath = finalPath.substring(4);
    return ProtectedDirectoryAttributes(
      finalPath: finalPath,
      securityDescriptor: sddl.value.toDartString(),
      isDirectory: attributes & FILE_ATTRIBUTE_DIRECTORY != 0,
      isReparsePoint: attributes & FILE_ATTRIBUTE_REPARSE_POINT != 0,
    );
  } finally {
    if (sddl.value != nullptr) LocalFree(sddl.value.cast());
    if (sd.value != nullptr) LocalFree(sd.value);
    if (handle != INVALID_HANDLE_VALUE) CloseHandle(handle);
    calloc.free(finalBuffer);
    calloc.free(sddl);
    calloc.free(sd);
    calloc.free(tag);
    calloc.free(nativePath);
  }
}

/// 删除某键下的一个值（键不存在/值不存在视为成功）。
bool registryDeleteValue(int hive, String subKey, String valueName) {
  final keyPtr = calloc<IntPtr>();
  final sub = subKey.toNativeUtf16();
  final name = valueName.toNativeUtf16();
  const keySetValue = 0x0002;
  try {
    final rc = RegOpenKeyEx(hive, sub, 0, keySetValue, keyPtr);
    if (rc == 2) return true; // ERROR_FILE_NOT_FOUND
    if (rc != 0) return false;
    final drc = RegDeleteValue(keyPtr.value, name);
    RegCloseKey(keyPtr.value);
    return drc == 0 || drc == 2;
  } finally {
    calloc.free(keyPtr);
    calloc.free(sub);
    calloc.free(name);
  }
}

/// 在 hive 下创建/打开键并写入一组值（字符串与 DWORD 混合）。
/// 返回是否全部成功。
bool registryWriteValues(int hive, String subKey, Map<String, Object> values) {
  final keyPtr = calloc<IntPtr>();
  final sub = subKey.toNativeUtf16();
  try {
    final rc = RegCreateKeyEx(
      hive,
      sub,
      0,
      nullptr,
      0,
      _keyWrite,
      nullptr,
      keyPtr,
      nullptr,
    );
    if (rc != 0) return false;
    final hKey = keyPtr.value;
    var ok = true;
    values.forEach((name, value) {
      final namePtr = name.toNativeUtf16();
      try {
        if (value is String) {
          final data = value.toNativeUtf16();
          final rc2 = RegSetValueEx(
            hKey,
            namePtr,
            0,
            _regSz,
            data.cast<Uint8>(),
            (value.length + 1) * 2,
          );
          calloc.free(data);
          ok = ok && rc2 == 0;
        } else if (value is int) {
          final data = calloc<Uint32>()..value = value;
          final rc2 = RegSetValueEx(
            hKey,
            namePtr,
            0,
            _regDword,
            data.cast<Uint8>(),
            4,
          );
          calloc.free(data);
          ok = ok && rc2 == 0;
        }
      } finally {
        calloc.free(namePtr);
      }
    });
    RegCloseKey(hKey);
    return ok;
  } finally {
    calloc.free(keyPtr);
    calloc.free(sub);
  }
}

/// 删除整棵注册表子树（不存在视为成功）。
bool registryDeleteTree(int hive, String subKey) {
  final sub = subKey.toNativeUtf16();
  try {
    final rc = RegDeleteTree(hive, sub);
    return rc == 0 || rc == 2; // ERROR_FILE_NOT_FOUND
  } finally {
    calloc.free(sub);
  }
}

/// 隐藏窗口启动退出后清理脚本（SW_HIDE）。
///
/// 不能用可见 cmd：控制台一旦被鼠标点选进入 QuickEdit「选择」模式就会挂起，
/// 用户看到的「清理残留窗口关不掉」正是这个。PowerShell 自身再带
/// -WindowStyle Hidden，双重保证不出现任何窗口。
bool spawnHiddenCleanup(String scriptPath) {
  final op = 'open'.toNativeUtf16();
  final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
  final exe = '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
  final file = exe.toNativeUtf16();
  final params =
      '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "$scriptPath"'
          .toNativeUtf16();
  try {
    final rc = ShellExecute(0, op, file, params, nullptr, 0 /* SW_HIDE */);
    return rc > 32;
  } finally {
    calloc.free(op);
    calloc.free(file);
    calloc.free(params);
  }
}

/// 以管理员身份重启指定 exe（ShellExecute runas）。返回是否已发起。
bool relaunchElevated(String exe, String parameters) {
  final op = 'runas'.toNativeUtf16();
  final file = exe.toNativeUtf16();
  final params = parameters.toNativeUtf16();
  try {
    final rc = ShellExecute(
      0,
      op,
      file,
      params,
      nullptr,
      1 /* SW_SHOWNORMAL */,
    );
    return rc > 32;
  } finally {
    calloc.free(op);
    calloc.free(file);
    calloc.free(params);
  }
}

/// ASIO COM 注册/反注册：一律走 **独立 regsvr32 子进程**。
///
/// 重要：不能用 `DynamicLibrary.open()` 在向导进程内加载该 DLL ——
/// dart:ffi 没有 close/FreeLibrary，向导会一直持有句柄：
/// ① 卸载时删除 auraasio_driver.dll 必然报「被占用」（占用者就是卸载程序自己）；
/// ② DLL 的 DllRegisterServer 是同步调用，一旦内部阻塞会冻结 UI isolate，
///    表现为安装进度永远停滞。子进程退出即释放，且 Process.run 是异步的。
/// 返回 regsvr32 退出码（0 = 成功）。
Future<int> registerAsioDll(String dllPath, {required bool register}) async {
  final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
  final exe = '$root\\System32\\regsvr32.exe';
  final r = await Process.run(exe, ['/s', if (!register) '/u', dllPath]);
  return r.exitCode;
}

const kGuardedImages = <String>[
  'auradsp_app.exe',
  'plugin_host_x64.exe',
  'plugin_host_x86.exe',
];

/// 解析 PowerShell 输出的 `pid|可执行文件路径` 行（与系统语言无关）。
Map<int, String> parseProcessPaths(String output) {
  final result = <int, String>{};
  for (final raw in output.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    final i = line.indexOf('|');
    if (i <= 0) continue;
    final id = int.tryParse(line.substring(0, i).trim());
    final exePath = line.substring(i + 1).trim();
    // 取不到路径的一律不碰：宁可漏杀，也不能误伤同名进程。
    if (id == null || exePath.isEmpty) continue;
    result[id] = exePath;
  }
  return result;
}

/// 只保留可执行文件确实位于本安装目录下的 PID（纯函数，可单测）。
///
/// 关键：`auradsp_app.exe` / `plugin_host_x64.exe` 都是通用名，网上存在同名软件；
/// 按进程名匹配会误杀。这里以 Win32_Process.ExecutablePath 为准，并排除
/// 系统 PID 与向导自身，避免 PID 复用或自杀。
Set<int> ownedProcessPids(Map<int, String> paths, String installDir) {
  if (installDir.trim().isEmpty) return <int>{};
  final root =
      p.windows.normalize(installDir.replaceAll('/', r'\')).toLowerCase();
  final prefix = root.endsWith(r'\') ? root : '$root\\';
  final owned = <int>{};
  paths.forEach((id, exePath) {
    if (id <= 4 || id == pid) return;
    final normalized =
        p.windows.normalize(exePath.replaceAll('/', r'\')).toLowerCase();
    if (normalized.startsWith(prefix)) owned.add(id);
  });
  return owned;
}

/// 进程枚举结果来源。生产走原生 Win32；测试可注入以覆盖错误路径。
typedef ProcessPathEnumerator = Map<int, String> Function();

/// 原生枚举所有进程的 `PID -> 完整可执行路径`。
///
/// 替代旧的 `powershell.exe Get-CimInstance Win32_Process`：后者在本机
/// 实测单次 2.5–7.7 秒，安装/卸载最多调用 4 次，是「步骤之间等很久」
/// 的主因。EnumProcesses + QueryFullProcessImageName 全在进程内完成，
/// 不启动任何子进程，也不依赖 WMI 服务。
///
/// 只返回能成功解析出路径的进程；拿不到路径的一律不列入，交给
/// [ownedProcessPids] 按路径核对，保持「绝不按名字误杀」的安全契约。
Map<int, String> nativeProcessPaths() {
  const queryLimitedInformation = 0x1000;
  const maxPath = 32767;
  final result = <int, String>{};
  final pids = calloc<Uint32>(4096);
  final needed = calloc<Uint32>();
  try {
    if (EnumProcesses(pids, 4096 * sizeOf<Uint32>(), needed) == 0) {
      return result;
    }
    final count = math.min(needed.value ~/ sizeOf<Uint32>(), 4096);
    final nameBuffer = calloc<Uint16>(maxPath).cast<Utf16>();
    final nameSize = calloc<Uint32>();
    try {
      for (var i = 0; i < count; ++i) {
        final pid = pids[i];
        if (pid == 0 || pid <= 4 || pid == currentPid) continue;
        final handle =
            OpenProcess(queryLimitedInformation, 0, pid);
        if (handle == 0) continue;
        try {
          nameSize.value = maxPath;
          if (QueryFullProcessImageName(handle, 0, nameBuffer, nameSize) == 0) {
            continue;
          }
          final path = nameBuffer.toDartString();
          if (path.isNotEmpty) result[pid] = path;
        } finally {
          CloseHandle(handle);
        }
      }
    } finally {
      calloc.free(nameBuffer);
      calloc.free(nameSize);
    }
  } finally {
    calloc.free(pids);
    calloc.free(needed);
  }
  return result;
}

int get currentPid => pid;

/// 枚举「路径确属本安装目录」的守卫进程。
/// 用原生进程枚举拿完整路径做核对，而不是只按名字匹配。
Future<List<int>> guardedPids({
  required String? installDir,
  ProcessPathEnumerator? enumerator,
}) async {
  if (installDir == null || installDir.trim().isEmpty) return <int>[];
  try {
    final paths = (enumerator ?? nativeProcessPaths)();
    return ownedProcessPids(paths, installDir).toList();
  } catch (_) {
    // 查询失败宁可不杀：绝不退化成按进程名全杀。
    return <int>[];
  }
}

/// 优雅关闭 → 等待 → **仅对复核过路径的 PID** 强杀。
/// 不使用 /F /IM（按名全杀）也不使用 /T（连带子进程树，可能杀到用户的 DAW）。
Future<void> closeGuardedProcesses({required String? installDir}) async {
  final pids = await guardedPids(installDir: installDir);
  if (pids.isEmpty) return;
  for (final id in pids) {
    await Process.run('taskkill', ['/PID', '$id']);
  }
  // 固定等待后再查一次即可，避免每轮轮询都启动一个 PowerShell 进程
  // （原实现最多 8 次 CIM 查询，既慢又推高内存）。
  await Future<void>.delayed(const Duration(milliseconds: 1200));
  // 强杀前重新核对路径：等待期间 PID 可能已被其它进程复用。
  final still = await guardedPids(installDir: installDir);
  for (final id in still) {
    await Process.run('taskkill', ['/F', '/PID', '$id']);
  }
  await Future<void>.delayed(const Duration(milliseconds: 300));
}

/// 解析 `reg query <key>` 输出为 名称→值（纯函数，可单测）。
///
/// 形如 `    InstallDir    REG_SZ    C:\Program Files\AuraDSP`；
/// 值内可能含空格（Program Files），所以用正则而非 split。
Map<String, String> parseRegQuery(String output) {
  final result = <String, String>{};
  final re = RegExp(
    r'^\s*(\S+)\s+REG_(?:SZ|EXPAND_SZ|DWORD|QWORD)\s+(.+?)\s*$',
    multiLine: true,
  );
  for (final m in re.allMatches(output)) {
    result[m.group(1)!] = m.group(2)!.trim();
  }
  return result;
}

/// 只读查询注册表键下的值；键不存在或 reg 失败时返回空表。
/// 用系统 `reg.exe` 而非未核实的 FFI 绑定，保证跨 Windows 版本可读。
Future<Map<String, String>> registryReadValues(int hive, String subKey) async {
  final hiveName = hive == kHkeyLocalMachine ? 'HKLM' : 'HKCU';
  try {
    final r = await Process.run('reg', ['query', '$hiveName\\$subKey']);
    if (r.exitCode != 0) return <String, String>{};
    return parseRegQuery(r.stdout.toString());
  } catch (_) {
    return <String, String>{};
  }
}
