/// Win32 系统集成层（设计 §5）：注册表、电量提权检查、ShellExecute、
/// ASIO 驱动 DLL 的 DllRegisterServer FFI、进程守卫（tasklist/taskkill）。
///
/// 注册表/令牌/ShellExecute 用 package:win32 的生成绑定（已按其
/// 5.15 源码核对签名）；其余走 dart:ffi 直调，避免未核实 API。
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';

const int kHkeyCurrentUser = 0x80000001;
const int kHkeyLocalMachine = 0x80000002;
const int _regSz = 1;
const int _regExpandSz = 2;
const int _regDword = 4;
const int _regQword = 11;
const int _keyWrite = 0x20006;
const int _tokenQuery = 0x0008;
const int _tokenElevation = 20;

/// 当前进程是否已提权（管理员）。
bool isElevated() {
  if (!Platform.isWindows) return false;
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

/// 系统工具的绝对路径（INS-50）：提权向导绝不裸名调用系统工具——
/// CreateProcess 搜索序把当前/工作目录排在 System32 之前，工作目录
/// 指向用户可写的安装目录 driver/ 时，预置同名 exe 即被管理员令牌
/// 执行。一律锚定 SystemRoot 下的固定位置，与 spawnHiddenCleanup /
/// registerAsioDll 既有口径一致。[systemRoot] 仅供单测注入。
String systemToolPath(String tool, {String? systemRoot}) {
  final root = (systemRoot ?? Platform.environment['SystemRoot'] ?? r'C:\Windows')
      .replaceAll('/', r'\');
  final trimmed = root.endsWith(r'\') ? root.substring(0, root.length - 1) : root;
  final name = tool.toLowerCase().replaceAll('.exe', '');
  return switch (name) {
    'powershell' =>
      '$trimmed\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
    'explorer' => '$trimmed\\explorer.exe',
    _ => '$trimmed\\System32\\$name.exe',
  };
}

/// 按 CommandLineToArgvW 规则拼命令行（纯函数，可单测）：含空格/引号
/// 的参数加引号，引号前的反斜杠与结尾反斜杠翻倍转义。
String windowsCommandLine(String exe, List<String> args) {
  String quote(String value) {
    if (value.isNotEmpty &&
        !value.contains(' ') &&
        !value.contains('\t') &&
        !value.contains('"')) {
      return value;
    }
    final out = StringBuffer('"');
    var backslashes = 0;
    for (final unit in value.codeUnits) {
      if (unit == 0x5C) {
        backslashes++;
        continue;
      }
      if (unit == 0x22) {
        out.write(r'\' * (backslashes * 2 + 1));
        out.write('"');
      } else {
        out.write(r'\' * backslashes);
        out.writeCharCode(unit);
      }
      backslashes = 0;
    }
    out.write(r'\' * (backslashes * 2));
    out.write('"');
    return out.toString();
  }

  return [exe, ...args].map(quote).join(' ');
}

final _duplicateTokenEx = _advapi32.lookupFunction<
    Int32 Function(IntPtr, Uint32, Pointer<Void>, Int32, Int32,
        Pointer<IntPtr>),
    int Function(int, int, Pointer<Void>, int, int, Pointer<IntPtr>)>(
  'DuplicateTokenEx',
);
final _createProcessWithTokenW = _advapi32.lookupFunction<
    Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Utf16>, Uint32,
        Pointer<Void>, Pointer<Utf16>, Pointer<Void>, Pointer<Void>),
    int Function(int, int, Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Void>,
        Pointer<Utf16>, Pointer<Void>, Pointer<Void>)>(
  'CreateProcessWithTokenW',
);

/// 以当前用户的非提权（linked）令牌启动程序（INS-52）：完成页从提权
/// 向导直接 Process.start 会让主应用/notepad/control 继承管理员令牌，
/// 主应用以管理员身份写配置、扫插件，污染用户数据属主。
///
/// 首选 TokenLinkedToken + CreateProcessWithTokenW 真降权；失败时退到
/// explorer.exe 代理（请求已在运行的 shell 以其自身中等完整性启动）。
/// 两条都失败返回 false，调用方不得退回提权直启。
bool launchUnelevated(
  String exe,
  List<String> args, {
  String? workingDirectory,
}) {
  if (!Platform.isWindows) return false;
  if (!isElevated()) {
    return _shellOpen(exe, args, workingDirectory: workingDirectory);
  }
  if (sizeOf<IntPtr>() == 8 && _launchWithLinkedToken(exe, args, workingDirectory)) {
    return true;
  }
  // explorer 代理：参数即目标命令行；shell 进程以中等完整性代为启动。
  final op = 'open'.toNativeUtf16();
  final file = systemToolPath('explorer').toNativeUtf16();
  final params = windowsCommandLine(exe, args).toNativeUtf16();
  try {
    return ShellExecute(0, op, file, params, nullptr, 1) > 32;
  } finally {
    calloc.free(op);
    calloc.free(file);
    calloc.free(params);
  }
}

/// 打开 Windows「设置 → 系统 → 声音」小面板（W-01，2026-12-29）。
///
/// 不能经 explorer.exe 代理传 control.exe mmsys.cpl：explorer 会把参数
/// 当普通路径解析失败并打开「文档」。ms-settings URI 直接交给 Settings
/// 应用；提权向导下经 explorer 代理以中等完整性打开，避免 Settings
/// 拒绝提权调用。失败时退回经典 mmsys.cpl 面板。
bool openWindowsSoundSettings() {
  if (!Platform.isWindows) return false;
  if (!isElevated()) {
    if (_shellOpen('ms-settings:sound', const [])) return true;
    return _shellOpen(systemToolPath('control'), const ['mmsys.cpl']);
  }
  if (sizeOf<IntPtr>() == 8 &&
      _launchWithLinkedToken(
        systemToolPath('explorer'),
        const ['ms-settings:sound'],
        null,
      )) {
    return true;
  }
  final op = 'open'.toNativeUtf16();
  final file = systemToolPath('explorer').toNativeUtf16();
  final params =
      windowsCommandLine('ms-settings:sound', const []).toNativeUtf16();
  try {
    if (ShellExecute(0, op, file, params, nullptr, 1) > 32) return true;
  } finally {
    calloc.free(op);
    calloc.free(file);
    calloc.free(params);
  }
  if (launchUnelevated(systemToolPath('control'), const ['mmsys.cpl'])) {
    return true;
  }
  return _shellOpen(systemToolPath('control'), const ['mmsys.cpl']);
}

bool _shellOpen(String exe, List<String> args, {String? workingDirectory}) {
  final op = 'open'.toNativeUtf16();
  final file = exe.toNativeUtf16();
  final params = args.map((a) => windowsCommandLine(a, const [])).join(' ');
  final paramsPtr = params.toNativeUtf16();
  final dirPtr = workingDirectory?.toNativeUtf16();
  try {
    return ShellExecute(0, op, file, paramsPtr, dirPtr ?? nullptr.cast<Utf16>(), 1) > 32;
  } finally {
    calloc.free(op);
    calloc.free(file);
    calloc.free(paramsPtr);
    if (dirPtr != null) calloc.free(dirPtr);
  }
}

bool _launchWithLinkedToken(
  String exe,
  List<String> args,
  String? workingDirectory,
) {
  const tokenQuery = 0x0008;
  const tokenDuplicate = 0x0002;
  const tokenLinkedToken = 19;
  const tokenAllAccess = 0x000F01FF;
  const securityImpersonation = 2;
  const tokenPrimary = 1;
  final token = calloc<IntPtr>();
  final linked = calloc<IntPtr>();
  final primary = calloc<IntPtr>();
  final len = calloc<Uint32>();
  // STARTUPINFOW（x64/ARM64 为 104 字节）与 PROCESS_INFORMATION（24 字节）
  // 只需零初始化 + cb；句柄回读后立即关闭，子进程独立存活。
  final startupInfo = calloc<Uint8>(104);
  final processInfo = calloc<Uint8>(24);
  Pointer<Utf16>? exePtr;
  Pointer<Utf16>? cmdPtr;
  Pointer<Utf16>? dirPtr;
  var openedToken = 0;
  var linkedToken = 0;
  var primaryToken = 0;
  try {
    if (OpenProcessToken(
          GetCurrentProcess(),
          tokenQuery | tokenDuplicate,
          token,
        ) ==
        0) {
      return false;
    }
    openedToken = token.value;
    if (GetTokenInformation(
          openedToken,
          tokenLinkedToken,
          linked,
          sizeOf<IntPtr>(),
          len,
        ) ==
        0) {
      return false;
    }
    linkedToken = linked.value;
    if (_duplicateTokenEx(
          linkedToken,
          tokenAllAccess,
          nullptr,
          securityImpersonation,
          tokenPrimary,
          primary,
        ) ==
        0) {
      return false;
    }
    primaryToken = primary.value;
    startupInfo.cast<Uint32>().value = 104; // STARTUPINFOW.cb
    exePtr = exe.toNativeUtf16();
    final cmdLine = windowsCommandLine(exe, args);
    cmdPtr = calloc<Uint16>(cmdLine.length + 1).cast<Utf16>();
    for (var i = 0; i < cmdLine.length; i++) {
      cmdPtr.cast<Uint16>()[i] = cmdLine.codeUnitAt(i);
    }
    dirPtr = workingDirectory?.toNativeUtf16();
    final ok = _createProcessWithTokenW(
      primaryToken,
      0,
      exePtr,
      cmdPtr,
      0,
      nullptr,
      dirPtr ?? nullptr.cast<Utf16>(),
      startupInfo.cast(),
      processInfo.cast(),
    );
    if (ok == 0) return false;
    final hProcess = processInfo.cast<IntPtr>()[0];
    final hThread = processInfo.cast<IntPtr>()[1];
    if (hThread != 0) CloseHandle(hThread);
    if (hProcess != 0) CloseHandle(hProcess);
    return true;
  } finally {
    if (primaryToken != 0) CloseHandle(primaryToken);
    if (linkedToken != 0) CloseHandle(linkedToken);
    if (openedToken != 0) CloseHandle(openedToken);
    if (exePtr != null) calloc.free(exePtr);
    if (cmdPtr != null) calloc.free(cmdPtr);
    if (dirPtr != null) calloc.free(dirPtr);
    calloc.free(processInfo);
    calloc.free(startupInfo);
    calloc.free(len);
    calloc.free(primary);
    calloc.free(linked);
    calloc.free(token);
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

/// REG_EXPAND_SZ 值包装（INS-57）：快照写回须保持原类型，
/// 裸 String 一律按 REG_SZ 写会把 %ProgramFiles% 类值改错类型。
class RegExpandStringValue {
  const RegExpandStringValue(this.value);
  final String value;
  @override
  bool operator ==(Object other) =>
      other is RegExpandStringValue && other.value == value;
  @override
  int get hashCode => value.hashCode;
  @override
  String toString() => value;
}

/// REG_QWORD 值包装（INS-57）：裸 int 按 REG_DWORD 写，超 32 位截断。
class RegQwordValue {
  const RegQwordValue(this.value);
  final int value;
  @override
  bool operator ==(Object other) =>
      other is RegQwordValue && other.value == value;
  @override
  int get hashCode => value.hashCode;
  @override
  String toString() => '$value';
}

/// reg query 解析出的带类型值：[type] 为 REG_* 名，[rawValue] 为
/// 输出原文（DWORD 为 0x 十六进制），[value] 为可直接写回的
/// Dart 值（String / int / [RegExpandStringValue] / [RegQwordValue]）。
class TypedRegValue {
  const TypedRegValue({
    required this.type,
    required this.rawValue,
    required this.value,
  });
  final String type;
  final String rawValue;
  final Object value;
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
        } else if (value is RegExpandStringValue) {
          final data = value.value.toNativeUtf16();
          final rc2 = RegSetValueEx(
            hKey,
            namePtr,
            0,
            _regExpandSz,
            data.cast<Uint8>(),
            (value.value.length + 1) * 2,
          );
          calloc.free(data);
          ok = ok && rc2 == 0;
        } else if (value is RegQwordValue) {
          final data = calloc<Uint64>()..value = value.value;
          final rc2 = RegSetValueEx(
            hKey,
            namePtr,
            0,
            _regQword,
            data.cast<Uint8>(),
            8,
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
        } else {
          ok = false; // 未知值类型不静默跳过（INS-58 标记可信度）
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
  final file = systemToolPath('powershell').toNativeUtf16();
  final params =
      '-NoProfile -NonInteractive -ExecutionPolicy Bypass '
              '-WindowStyle Hidden -File "$scriptPath"'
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

/// 清理脚本的 -EncodedCommand 参数（纯函数，可单测；INS-59）：
/// 脚本正文经 UTF-16LE + Base64 走命令行，不落盘——提权且无受保护
/// session 时也不必把脚本写进用户可写的 %TEMP% 再以管理员执行
/// （可被同用户进程在启动前改写）。Base64 字符集无引号/空格，
/// 参数拼接安全。
String cleanupEncodedCommand(String script) {
  final bytes = <int>[];
  for (final unit in script.codeUnits) {
    bytes.add(unit & 0xFF);
    bytes.add((unit >> 8) & 0xFF);
  }
  return base64Encode(bytes);
}

/// 编码后命令行是否在 CreateProcess 上限内留有余量（纯函数）。
bool cleanupFitsEncodedCommand(String script) =>
    cleanupEncodedCommand(script).length <= 24000;

/// 以 -EncodedCommand 隐藏启动清理脚本正文（不落盘，见上）。
bool spawnHiddenCleanupScript(String script) {
  final op = 'open'.toNativeUtf16();
  final file = systemToolPath('powershell').toNativeUtf16();
  final params =
      '-NoProfile -NonInteractive -ExecutionPolicy Bypass '
              '-WindowStyle Hidden -EncodedCommand '
              '${cleanupEncodedCommand(script)}'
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

/// 以管理员身份重启并等待子进程结束，返回其退出码（INS-51）。
///
/// 用 ShellExecuteExW + SEE_MASK_NOCLOSEPROCESS 拿到进程句柄；
/// UAC 取消、启动失败、等待失败或读不到退出码均返回 null。
int? relaunchElevatedAndWait(String exe, String parameters) {
  if (!Platform.isWindows) return null;
  const seeMaskNoCloseProcess = 0x00000040;
  final sei = calloc<SHELLEXECUTEINFO>();
  final op = 'runas'.toNativeUtf16();
  final file = exe.toNativeUtf16();
  final params = parameters.toNativeUtf16();
  try {
    sei.ref.cbSize = sizeOf<SHELLEXECUTEINFO>();
    sei.ref.fMask = seeMaskNoCloseProcess;
    sei.ref.hwnd = 0;
    sei.ref.lpVerb = op;
    sei.ref.lpFile = file;
    sei.ref.lpParameters = params;
    sei.ref.lpDirectory = nullptr;
    sei.ref.nShow = 1 /* SW_SHOWNORMAL */;
    if (ShellExecuteEx(sei) == 0) return null;
    final hProcess = sei.ref.hProcess;
    if (hProcess == 0) return null;
    try {
      if (WaitForSingleObject(hProcess, INFINITE) != 0) return null;
      final code = calloc<Uint32>();
      try {
        if (GetExitCodeProcess(hProcess, code) == 0) return null;
        return code.value;
      } finally {
        calloc.free(code);
      }
    } finally {
      CloseHandle(hProcess);
    }
  } finally {
    calloc.free(op);
    calloc.free(file);
    calloc.free(params);
    calloc.free(sei);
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
  final exe = systemToolPath('regsvr32');
  final r = await Process.run(exe, ['/s', if (!register) '/u', dllPath]);
  return r.exitCode;
}

const kGuardedImages = <String>[
  'auradsp_app.exe',
  'plugin_host_x64.exe',
  'plugin_host_x86.exe',
  'plugin_host_arm64.exe',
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
///
/// **镜像白名单（2026-12-12）**：路径在安装目录下还不够——安装目录里可能
/// 被用户放入任意可执行文件（自建脚本、第三方工具）。只有 [kGuardedImages]
/// 里的镜像才允许被关闭，其余一律不动。此前的 PowerShell 查询带这个过滤，
/// 改用原生枚举时漏掉了，等于放宽了「只关 AuraDSP 自己的进程」的契约。
Set<int> ownedProcessPids(Map<int, String> paths, String installDir) {
  if (installDir.trim().isEmpty) return <int>{};
  final root =
      p.windows.normalize(installDir.replaceAll('/', r'\')).toLowerCase();
  final prefix = root.endsWith(r'\') ? root : '$root\\';
  final guarded = kGuardedImages.map((e) => e.toLowerCase()).toSet();
  final owned = <int>{};
  paths.forEach((id, exePath) {
    if (id <= 4 || id == pid) return;
    final normalized =
        p.windows.normalize(exePath.replaceAll('/', r'\')).toLowerCase();
    if (!normalized.startsWith(prefix)) return;
    // 目录归属之外还要看镜像名：安装目录里的非白名单可执行文件不动
    final image = p.windows.basename(normalized).toLowerCase();
    if (!guarded.contains(image)) return;
    owned.add(id);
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
/// EnumProcesses 缓冲扩容判定（纯函数，可单测；INS-53）：
/// [neededBytes] 为 API 回报的所需字节数。缓冲恰好装满时无法区分
/// 「正好这么多」与「已被截断」，故 needed >= 容量即扩容重试，
/// 直到 count < 容量。返回新容量（PID 数），无需扩容返回 null；
/// 超过硬顶返回 null 并由调用方按已有结果收尾（防异常回报死循环）。
int? nextProcessBufferCapacity(int capacity, int neededBytes) {
  const maxCapacity = 1 << 20;
  if (neededBytes < capacity * sizeOf<Uint32>()) return null;
  if (capacity >= maxCapacity) return null;
  final neededCount = neededBytes ~/ sizeOf<Uint32>() + 1024;
  final grown = capacity * 2 > neededCount ? capacity * 2 : neededCount;
  return grown > maxCapacity ? maxCapacity : grown;
}

Map<int, String> nativeProcessPaths() {
  const queryLimitedInformation = 0x1000;
  const maxPath = 32767;
  final result = <int, String>{};
  var capacity = 4096;
  // INS-53：固定 4096 缓冲在进程数超限时静默截断，守卫进程落在
  // 截断区则 guardedPids 返回空、覆盖安装撞占用且无提示。按
  // lpcbNeeded 扩容重试，直到回报 count < 容量才采信结果。
  while (true) {
    final pids = calloc<Uint32>(capacity);
    final needed = calloc<Uint32>();
    try {
      if (EnumProcesses(pids, capacity * sizeOf<Uint32>(), needed) == 0) {
        return result;
      }
      final grown = nextProcessBufferCapacity(capacity, needed.value);
      if (grown != null) {
        capacity = grown;
        continue;
      }
      final count = math.min(needed.value ~/ sizeOf<Uint32>(), capacity);
      final nameBuffer = calloc<Uint16>(maxPath).cast<Utf16>();
      final nameSize = calloc<Uint32>();
      try {
        for (var i = 0; i < count; ++i) {
          final pid = pids[i];
          if (pid == 0 || pid <= 4 || pid == currentPid) continue;
          final handle = OpenProcess(queryLimitedInformation, 0, pid);
          if (handle == 0) continue;
          try {
            nameSize.value = maxPath;
            if (QueryFullProcessImageName(handle, 0, nameBuffer, nameSize) ==
                0) {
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
      return result;
    } finally {
      calloc.free(pids);
      calloc.free(needed);
    }
  }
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
    await Process.run(systemToolPath('taskkill'), ['/PID', '$id']);
  }
  // 固定等待后再查一次即可，避免每轮轮询都启动一个 PowerShell 进程
  // （原实现最多 8 次 CIM 查询，既慢又推高内存）。
  await Future<void>.delayed(const Duration(milliseconds: 1200));
  // 强杀前重新核对路径：等待期间 PID 可能已被其它进程复用。
  final still = await guardedPids(installDir: installDir);
  for (final id in still) {
    await Process.run(systemToolPath('taskkill'), ['/F', '/PID', '$id']);
  }
  await Future<void>.delayed(const Duration(milliseconds: 300));
}

/// 解析 `reg query <key>` 输出为 名称→值（纯函数，可单测）。
///
/// 形如 `    InstallDir    REG_SZ    C:\Program Files\AuraDSP`；
/// 值内可能含空格（Program Files），所以用正则而非 split。
Map<String, String> parseRegQuery(String output) => {
  for (final e in parseRegQueryTyped(output).entries) e.key: e.value.rawValue,
};

/// 解析 `reg query` 输出为 名称→带类型值（纯函数，可单测；INS-57）。
/// REG_DWORD/QWORD 的输出是 0x 十六进制，须按十六进制解析——旧
/// 实现丢类型、写回时按十进制 tryParse 得 null 回退字符串，
/// EstimatedSize/NoModify/NoRepair 与 REG_EXPAND_SZ 被静默改成
/// REG_SZ。解析失败的数值保留原文字符串，不臆测。
Map<String, TypedRegValue> parseRegQueryTyped(String output) {
  final result = <String, TypedRegValue>{};
  final re = RegExp(
    r'^\s*(\S+)\s+(REG_(?:SZ|EXPAND_SZ|DWORD|QWORD))\s+(.+?)\s*$',
    multiLine: true,
  );
  for (final m in re.allMatches(output)) {
    final name = m.group(1)!;
    final type = m.group(2)!;
    final raw = m.group(3)!.trim();
    final Object value = switch (type) {
      'REG_DWORD' => _parseRegInteger(raw) ?? raw,
      'REG_QWORD' => () {
        final parsed = _parseRegInteger(raw);
        return parsed == null ? raw : RegQwordValue(parsed);
      }(),
      'REG_EXPAND_SZ' => RegExpandStringValue(raw),
      _ => raw,
    };
    result[name] = TypedRegValue(type: type, rawValue: raw, value: value);
  }
  return result;
}

/// reg query 数值原文 → int：0x 前缀按十六进制，无前缀按十进制。
int? _parseRegInteger(String raw) {
  final v = raw.trim();
  if (v.toLowerCase().startsWith('0x')) {
    return int.tryParse(v.substring(2), radix: 16);
  }
  return int.tryParse(v);
}

/// 带类型快照 → 可写回的注册表值表（纯函数，可单测；INS-57）。
Map<String, Object> restoreTypedRegValues(
  Map<String, TypedRegValue> snapshot,
) => {for (final e in snapshot.entries) e.key: e.value.value};

/// 只读查询注册表键下的值；键不存在或 reg 失败时返回空表。
/// 用系统 `reg.exe` 而非未核实的 FFI 绑定，保证跨 Windows 版本可读。
Future<Map<String, String>> registryReadValues(int hive, String subKey) async {
  final hiveName = hive == kHkeyLocalMachine ? 'HKLM' : 'HKCU';
  try {
    final r = await Process.run(systemToolPath('reg'), ['query', '$hiveName\\$subKey']);
    if (r.exitCode != 0) return <String, String>{};
    return parseRegQuery(r.stdout.toString());
  } catch (_) {
    return <String, String>{};
  }
}

/// 只读查询注册表键下的带类型值（快照写回用，INS-57）；
/// 键不存在或 reg 失败时返回空表。
Future<Map<String, TypedRegValue>> registryReadTypedValues(
  int hive,
  String subKey,
) async {
  final hiveName = hive == kHkeyLocalMachine ? 'HKLM' : 'HKCU';
  try {
    final r = await Process.run(systemToolPath('reg'), [
      'query',
      '$hiveName\\$subKey',
    ]);
    if (r.exitCode != 0) return <String, TypedRegValue>{};
    return parseRegQueryTyped(r.stdout.toString());
  } catch (_) {
    return <String, TypedRegValue>{};
  }
}
