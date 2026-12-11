"""枚举目标进程虚拟内存区域，按类型/MappedFileName 归集占用。

用 VirtualQueryEx 走一遍地址空间，这是不需要调试器附加的只读取证，
能直接回答"1.2G 到底落在哪类内存里"。
"""
import ctypes
import ctypes.wintypes as w
import collections
import sys

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding='utf-8')
    except Exception:
        pass

k32 = ctypes.WinDLL('kernel32', use_last_error=True)
psapi = ctypes.WinDLL('psapi', use_last_error=True)

PROCESS_QUERY_INFORMATION = 0x0400
PROCESS_VM_READ = 0x0010


class MEMORY_BASIC_INFORMATION64(ctypes.Structure):
    _fields_ = [
        ('BaseAddress', ctypes.c_ulonglong),
        ('AllocationBase', ctypes.c_ulonglong),
        ('AllocationProtect', w.DWORD),
        ('__alignment1', w.DWORD),
        ('RegionSize', ctypes.c_ulonglong),
        ('State', w.DWORD),
        ('Protect', w.DWORD),
        ('Type', w.DWORD),
        ('__alignment2', w.DWORD),
    ]


MEM_COMMIT = 0x1000
MEM_FREE = 0x10000
MEM_RESERVE = 0x2000
MEM_PRIVATE = 0x20000
MEM_MAPPED = 0x40000
MEM_IMAGE = 0x1000000

TYPE_NAMES = {MEM_PRIVATE: 'PRIVATE', MEM_MAPPED: 'MAPPED', MEM_IMAGE: 'IMAGE',
              MEM_RESERVE: 'RESERVE'}


def main():
    pid = int(sys.argv[1])
    h = k32.OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, False, pid)
    if not h:
        print('OpenProcess failed err=%d' % ctypes.get_last_error())
        return 1
    try:
        k32.VirtualQueryEx.argtypes = [
            w.HANDLE, ctypes.c_void_p,
            ctypes.POINTER(MEMORY_BASIC_INFORMATION64), ctypes.c_size_t]
        k32.VirtualQueryEx.restype = ctypes.c_size_t

        addr = 0
        max_addr = 0x7FFFFFFFFFFF
        by_type = collections.Counter()
        by_type_count = collections.Counter()
        modules = collections.Counter()
        biggest = []
        PAGE_READWRITE = 0x04
        PRIVATE_RW = collections.Counter()

        while addr < max_addr:
            mbi = MEMORY_BASIC_INFORMATION64()
            r = k32.VirtualQueryEx(h, ctypes.c_void_p(addr),
                                   ctypes.byref(mbi), ctypes.sizeof(mbi))
            if not r or mbi.RegionSize == 0:
                break  # TLS-137: query failed; do not crawl on

            size = mbi.RegionSize
            if mbi.State == MEM_COMMIT:
                tname = TYPE_NAMES.get(mbi.Type, 'OTHER(%#x)' % mbi.Type)
                by_type[tname] += size
                by_type_count[tname] += 1
                if size >= 4 * 1024 * 1024:
                    biggest.append((size, mbi.BaseAddress, tname, mbi.Protect))
                # 私有可写大块：堆与未标注分配的典型落点
                if mbi.Type == MEM_PRIVATE and mbi.Protect == PAGE_READWRITE:
                    PRIVATE_RW[size // 65536] += 1
                if mbi.Type == MEM_MAPPED or mbi.Type == MEM_IMAGE:
                    buf = ctypes.create_unicode_buffer(512)
                    got = psapi.GetMappedFileNameW(h, ctypes.c_void_p(
                        mbi.BaseAddress), buf, 512)
                    if got:
                        nm = buf.value.split('\\')[-1]
                        modules[nm] += size
            _next = mbi.BaseAddress + mbi.RegionSize
            if _next <= addr:
                break  # TLS-137: non-monotonic address
            addr = _next

        print('=== COMMITTED BY TYPE ===')
        total = 0
        for k, v in by_type.most_common():
            print('%-12s %10.1f MB  (%d regions)' % (k, v / 1048576, by_type_count[k]))
            total += v
        print('TOTAL %.1f MB' % (total / 1048576))

        print()
        print('=== MAPPED/IMAGE BY MODULE (>=8MB) ===')
        any_mod = False
        for k, v in modules.most_common(20):
            if v >= 8 * 1048576:
                print('%-45s %8.1f MB' % (k, v / 1048576))
                any_mod = True
        if not any_mod:
            print('(none >= 8MB)')

        print()
        print('=== LARGEST COMMITTED REGIONS (>=32MB) ===')
        for size, base, tname, prot in sorted(biggest, reverse=True)[:25]:
            if size >= 32 * 1048576:
                print('  %#012x  %8.1f MB  %-8s prot=%#x' %
                      (base, size / 1048576, tname, prot))
    finally:
        k32.CloseHandle(h)
    return 0


if __name__ == '__main__':
    sys.exit(main())
