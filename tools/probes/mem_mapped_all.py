"""列出所有 MAPPED/IMAGE 段及其文件名，识别堆段与驱动内存。"""
import ctypes
import ctypes.wintypes as w
import collections
import os
import sys

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding='utf-8')
    except Exception:
        pass

k32 = ctypes.WinDLL('kernel32', use_last_error=True)
psapi = ctypes.WinDLL('psapi')
PROCESS_QUERY_INFORMATION = 0x0400
PROCESS_VM_READ = 0x0010
MEM_COMMIT = 0x1000
MEM_MAPPED = 0x40000
MEM_IMAGE = 0x1000000


class MBI(ctypes.Structure):
    _fields_ = [
        ('BaseAddress', ctypes.c_ulonglong),
        ('AllocationBase', ctypes.c_ulonglong),
        ('AllocationProtect', w.DWORD),
        ('__a1', w.DWORD),
        ('RegionSize', ctypes.c_ulonglong),
        ('State', w.DWORD),
        ('Protect', w.DWORD),
        ('Type', w.DWORD),
        ('__a2', w.DWORD),
    ]


def main():
    pid = int(sys.argv[1])
    h = k32.OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, False, pid)
    if not h:
        print('OpenProcess failed')
        return 1
    k32.VirtualQueryEx.restype = ctypes.c_size_t
    k32.VirtualQueryEx.argtypes = [w.HANDLE, ctypes.c_void_p,
                                   ctypes.POINTER(MBI), ctypes.c_size_t]
    try:
        mods = collections.Counter()
        cnt = collections.Counter()
        addr = 0
        while addr < 0x7FFFFFFFFFFF:
            m = MBI()
            r = k32.VirtualQueryEx(h, ctypes.c_void_p(addr),
                                   ctypes.byref(m), ctypes.sizeof(m))
            if not r or m.RegionSize == 0:
                break  # TLS-137: query failed; do not crawl on

            if m.State == MEM_COMMIT and m.Type in (MEM_MAPPED, MEM_IMAGE):
                buf = ctypes.create_unicode_buffer(512)
                if psapi.GetMappedFileNameW(h, ctypes.c_void_p(m.BaseAddress),
                                            buf, 512):
                    # 用 os.path.basename 避免反斜杠转义问题
                    nm = os.path.basename(buf.value)
                    mods[nm] += m.RegionSize
                    cnt[nm] += 1
            _next = m.BaseAddress + m.RegionSize
            if _next <= addr:
                break  # TLS-137: non-monotonic address
            addr = _next
        print('=== ALL MAPPED/IMAGE SECTIONS (by file) ===')
        for k, v in mods.most_common(30):
            print('%-50s %8.1f MB (%d)' % (k, v / 1048576, cnt[k]))
        print()
        print('total = %.1f MB' % (sum(mods.values()) / 1048576))
    finally:
        k32.CloseHandle(h)
    return 0


if __name__ == '__main__':
    sys.exit(main())
