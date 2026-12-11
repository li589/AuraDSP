"""找出映射了目标路径子串文件的进程（含只有 section 映射的进程）。
用法: find_file_holders.py [子串，默认 auradsp]"""
import ctypes
import ctypes.wintypes as w
import sys

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding='utf-8')
    except Exception:
        pass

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
    k32.K32EnumProcesses.argtypes = [ctypes.c_void_p, w.DWORD,
                                     ctypes.POINTER(w.DWORD)]
    # TLS-139: check return value and grow until the pid list fits
    cap = 4096
    while True:
        arr = (ctypes.c_ulong * cap)()
        need = w.DWORD()
        if not k32.K32EnumProcesses(arr, ctypes.sizeof(arr),
                                    ctypes.byref(need)):
            print('K32EnumProcesses failed')
            return 1
        if need.value < ctypes.sizeof(arr):
            break
        cap *= 2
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
                    break  # TLS-137: query failed; do not crawl on

                if m.State == MEM_COMMIT and m.Type in (MEM_IMAGE, MEM_MAPPED):
                    buf = ctypes.create_unicode_buffer(1024)
                    if psapi.GetMappedFileNameW(h, ctypes.c_void_p(m.BaseAddress),
                                                buf, 1024):
                        nm = buf.value.lower()
                        if target in nm:
                            hits.add(buf.value)
                _next = m.BaseAddress + m.RegionSize
                if _next <= addr:
                    break  # TLS-137: non-monotonic address
                addr = _next
            if hits:
                # TLS-139: wide buffer with correct size in/out
                b = ctypes.create_unicode_buffer(1024)
                q = w.DWORD(1024)
                k32.QueryFullProcessImageNameW.argtypes = [
                    w.HANDLE, w.DWORD, w.LPWSTR, ctypes.POINTER(w.DWORD)]
                k32.QueryFullProcessImageNameW.restype = w.BOOL
                name = b.value if k32.QueryFullProcessImageNameW(
                    h, 0, b, ctypes.byref(q)) else '(name query failed)'
                print('PID %d  %s' % (pid, name))
                shown = sorted(hits)
                for f in shown[:5]:
                    print('    ->', f)
                if len(shown) > 5:
                    print('    -> ... and %d more' % (len(shown) - 5))
        finally:
            k32.CloseHandle(h)
    return 0


if __name__ == '__main__':
    sys.exit(main())
