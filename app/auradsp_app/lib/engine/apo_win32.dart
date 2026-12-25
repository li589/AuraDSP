// apo_win32.dart — APO/ASIO 共享块发布者与遥测读者共用的 Win32 惰性绑定。
import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// kernel32/advapi32 的惰性绑定（映射与安全描述符 API）。
class ApoWin32 {
  ApoWin32() {
    final k32 = DynamicLibrary.open('kernel32.dll');
    final a32 = DynamicLibrary.open('advapi32.dll');
    createFileMappingW = k32.lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>,
            Uint32, Uint32, Uint32, Pointer<Utf16>),
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>, int, int,
            int, Pointer<Utf16>)>('CreateFileMappingW');
    openFileMappingW = k32.lookupFunction<
        Pointer<Void> Function(Uint32, Int32, Pointer<Utf16>),
        Pointer<Void> Function(int, int, Pointer<Utf16>)>(
        'OpenFileMappingW');
    mapViewOfFile = k32.lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Uint32, Uint32, Uint32,
            IntPtr),
        Pointer<Void> Function(Pointer<Void>, int, int, int, int)>(
        'MapViewOfFile');
    unmapViewOfFile = k32.lookupFunction<Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)>('UnmapViewOfFile');
    closeHandle = k32.lookupFunction<Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)>('CloseHandle');
    localFree = k32.lookupFunction<Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)>('LocalFree');
    convertSddl = a32.lookupFunction<
        Int32 Function(Pointer<Utf16>, Uint32, Pointer<Pointer<Void>>,
            Pointer<Uint32>),
        int Function(Pointer<Utf16>, int, Pointer<Pointer<Void>>,
            Pointer<Uint32>)>(
        'ConvertStringSecurityDescriptorToSecurityDescriptorW');
  }

  late final Pointer<Void> Function(
      Pointer<Void>, Pointer<Void>, int, int, int, Pointer<Utf16>)
      createFileMappingW;
  late final Pointer<Void> Function(int, int, Pointer<Utf16>)
      openFileMappingW;
  late final Pointer<Void> Function(Pointer<Void>, int, int, int, int)
      mapViewOfFile;
  late final int Function(Pointer<Void>) unmapViewOfFile;
  late final int Function(Pointer<Void>) closeHandle;
  late final Pointer<Void> Function(Pointer<Void>) localFree;
  late final int Function(
      Pointer<Utf16>, int, Pointer<Pointer<Void>>, Pointer<Uint32>)
      convertSddl;
}

ApoWin32? _apoWin32Cache;
ApoWin32 apoWin32() => _apoWin32Cache ??= ApoWin32();

final class ApoSecurityAttributes extends Struct {
  @Uint32()
  external int nLength;
  external Pointer<Void> lpSecurityDescriptor;
  @Int32()
  external int bInheritHandle;
}

const int apoPageReadWrite = 0x04;
const int apoFileMapAllAccess = 0x000F001F;
const int apoFileMapRead = 0x00000004;
