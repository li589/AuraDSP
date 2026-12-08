"""找出打开了 dist 目录下文件的进程（含只有 section 映射的进程）。"""
import ctypes
import ctypes.wintypes as w
import sys

k32 = ctypes.WinDLL('kernel32', use_last_error=True)
ntdll = ctypes.WinDLL('ntdll')

PROCESS_QUERY_INFORMATION = 0x0400
PROCESS_VM_READ = 0x0010
MEM_IMAGE = 0x1000000
MEM_MAPPED = 0x40000
MEM_COMMIT = 0x1000


class MBI(ctypes.Structure):
    _fields_ = [
        ('BaseAddress', ctypes.c_ulonglong),
        ('AllocationBase', ctypes.c_ulonglong),
        ('AllocationProtect', w.DWORD), ('__a1', w.DWORD),
        ('RegionSize', ctypes.c_ulonglong),
        ('State', w.DWORD), ('Protect', w.DWORD),
        ('Type', w.DWORD), ('__a2', w.DWORD),
    ]


def main():
    target = sys.argv[1].lower() if len(sys.argv) > 1 else 'auradsp'
    k32.K32EnumProcesses.restype = w.BOOL
    arr = (ctypes.c_ulong * 4096)()
    need = w.DWORD()
    k32.K32EnumProcesses(ctypes.byref(arr), ctypes.sizeof(arr), ctypes.byref(need))
    psapi = ctypes.WinDLL('psapi')

    for i in range(need.value // 4):
        pid = arr[i]
        if not pid:
            continue
        h = k32.OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, False, pid)
        if not h:
            continue
        try:
            k32.VirtualQueryEx.restype = ctypes.c_size_t
            k32.VirtualQueryEx.argtypes = [w.HANDLE, ctypes.c_void_p,
                                           ctypes.POINTER(MBI), ctypes.c_size_t]
            hits = set()
            addr = 0
            while addr < 0x7FFFFFFFFFFF:
                m = MBI()
                r = k32.VirtualQueryEx(h, ctypes.c_void_p(addr),
                                       ctypes.byref(m), ctypes.sizeof(m))
                if not r or m.RegionSize == 0:
                    addr += 0x10000
                    continue
                if m.State == MEM_COMMIT and m.Type in (MEM_IMAGE, MEM_MAPPED):
                    buf = ctypes.create_unicode_buffer(1024)
                    if psapi.GetMappedFileNameW(h, ctypes.c_void_p(m.BaseAddress),
                                                buf, 1024):
                        nm = buf.value.lower()
                        if target in nm and 'dist' in nm:
                            hits.add(buf.value)
                addr = m.BaseAddress + m.RegionSize
            if hits:
                b = ctypes.create_string_buffer(512)
                q = ctypes.c_ulong()
                k32.QueryFullProcessImageNameW(h, 0, b, ctypes.byref(q))
                print('PID %d  %s' % (pid, b.value.decode('utf-8', 'ignore')))
                for f in sorted(hits)[:5]:
                    print('    ->', f)
        finally:
            k32.CloseHandle(h)
    return 0


if __name__ == '__main__':
    sys.exit(main())
