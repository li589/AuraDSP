"""切页前后对照测量：记录关键指标并计算差值。"""
import ctypes
import ctypes.wintypes as w
import sys

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding='utf-8')
    except Exception:
        pass
import json
import os

k32 = ctypes.WinDLL('kernel32', use_last_error=True)
psapi = ctypes.WinDLL('psapi')
PROCESS_QUERY_INFORMATION = 0x0400
PROCESS_VM_READ = 0x0010
MEM_COMMIT = 0x1000
MEM_PRIVATE = 0x20000
PAGE_READWRITE = 0x04


class PMC(ctypes.Structure):
    _fields_ = [
        ('cb', w.DWORD), ('PageFaultCount', w.DWORD),
        ('PeakWorkingSetSize', ctypes.c_size_t),
        ('WorkingSetSize', ctypes.c_size_t),
        ('QuotaPeakPagedPoolUsage', ctypes.c_size_t),
        ('QuotaPagedPoolUsage', ctypes.c_size_t),
        ('QuotaPeakNonPagedPoolUsage', ctypes.c_size_t),
        ('QuotaNonPagedPoolUsage', ctypes.c_size_t),
        ('PagefileUsage', ctypes.c_size_t),
        ('PeakPagefileUsage', ctypes.c_size_t),
    ]


class MBI(ctypes.Structure):
    _fields_ = [
        ('BaseAddress', ctypes.c_ulonglong),
        ('AllocationBase', ctypes.c_ulonglong),
        ('AllocationProtect', w.DWORD), ('__a1', w.DWORD),
        ('RegionSize', ctypes.c_ulonglong),
        ('State', w.DWORD), ('Protect', w.DWORD),
        ('Type', w.DWORD), ('__a2', w.DWORD),
    ]


def measure(pid):
    h = k32.OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, False, pid)
    if not h:
        return None
    try:
        m = PMC()
        m.cb = ctypes.sizeof(PMC)
        psapi.GetProcessMemoryInfo(h, ctypes.byref(m), ctypes.sizeof(m))

        k32.VirtualQueryEx.restype = ctypes.c_size_t
        k32.VirtualQueryEx.argtypes = [w.HANDLE, ctypes.c_void_p,
                                       ctypes.POINTER(MBI), ctypes.c_size_t]
        addr = 0
        big_n = 0
        big_mb = 0
        while addr < 0x7FFFFFFFFFFF:
            v = MBI()
            r = k32.VirtualQueryEx(h, ctypes.c_void_p(addr),
                                   ctypes.byref(v), ctypes.sizeof(v))
            if not r or v.RegionSize == 0:
                break  # TLS-137: query failed; do not crawl on

            if (v.State == MEM_COMMIT and v.Type == MEM_PRIVATE
                    and v.Protect == PAGE_READWRITE
                    and v.RegionSize >= 20 * 1048576):
                big_n += 1
                big_mb += v.RegionSize
            _next = v.BaseAddress + v.RegionSize
            if _next <= addr:
                break  # TLS-137: non-monotonic address
            addr = _next
        return {
            'ws_mb': m.WorkingSetSize / 1048576,
            'peak_mb': m.PeakWorkingSetSize / 1048576,
            'priv_mb': m.PagefileUsage / 1048576,
            'big_n': big_n,
            'big_mb': big_mb / 1048576,
        }
    finally:
        k32.CloseHandle(h)


def main():
    pid = int(sys.argv[1])
    label = sys.argv[2] if len(sys.argv) > 2 else 'now'
    d = measure(pid)
    if d is None:
        print('process gone')
        return 1
    print('[%s] WS=%.0fMB  Private=%.0fMB  Peak=%.0fMB  big>=20MB: %d blocks / %.0fMB'
          % (label, d['ws_mb'], d['priv_mb'], d['peak_mb'], d['big_n'], d['big_mb']))
    return 0


if __name__ == '__main__':
    sys.exit(main())
