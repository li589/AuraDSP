"""统计 PRIVATE 可写大块的数量与总量分布，判断是否为规律性大分配。"""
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
PROCESS_QUERY_INFORMATION = 0x0400
PROCESS_VM_READ = 0x0010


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


MEM_COMMIT = 0x1000
MEM_PRIVATE = 0x20000
PAGE_READWRITE = 0x04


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
        # 按 MB 取整分桶，看是否存在同尺寸的重复大块
        buckets = collections.Counter()
        bucket_bytes = collections.Counter()
        addr = 0
        rows = []
        while addr < 0x7FFFFFFFFFFF:
            mbi = MBI()
            r = k32.VirtualQueryEx(h, ctypes.c_void_p(addr),
                                   ctypes.byref(mbi), ctypes.sizeof(mbi))
            if not r or mbi.RegionSize == 0:
                break  # TLS-137: query failed; do not crawl on

            if (mbi.State == MEM_COMMIT and mbi.Type == MEM_PRIVATE
                    and mbi.Protect == PAGE_READWRITE):
                mb = round(mbi.RegionSize / 1048576)
                buckets[mb] += 1
                bucket_bytes[mb] += mbi.RegionSize
                rows.append((mbi.RegionSize, mbi.BaseAddress, mbi.AllocationBase))
            _next = mbi.BaseAddress + mbi.RegionSize
            if _next <= addr:
                break  # TLS-137: non-monotonic address
            addr = _next

        print('=== PRIVATE RW REGION SIZE DISTRIBUTION ===')
        print('%8s %8s %14s' % ('MB(bucket)', 'count', 'total MB'))
        for mb, cnt in sorted(buckets.items(), key=lambda kv: -bucket_bytes[kv[0]])[:20]:
            print('%8d %8d %14.1f' % (mb, cnt, bucket_bytes[mb] / 1048576))

        print()
        total = sum(bucket_bytes.values())
        big = sum(v for k, v in bucket_bytes.items() if k >= 20)
        print('PRIVATE RW total   = %.1f MB' % (total / 1048576))
        print('  of which >=20MB  = %.1f MB (%d regions)'
              % (big / 1048576, sum(c for k, c in buckets.items() if k >= 20)))
        print()
        print('=== SAME-SIZE PAIRS (alloc 相同 AllocationBase 的分段) ===')
        alloc = collections.Counter()
        for size, base, ab in rows:
            alloc[ab] += size
        for ab, sz in sorted(alloc.items(), key=lambda kv: -kv[1])[:15]:
            if sz >= 20 * 1048576:
                print('  allocbase=%#012x total=%8.1f MB' % (ab, sz / 1048576))
    finally:
        k32.CloseHandle(h)
    return 0


if __name__ == '__main__':
    sys.exit(main())
