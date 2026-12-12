"""对 PRIVATE 大块做内容采样，识别是否为零填充、纹理数据或堆元数据。"""
import ctypes
import ctypes.wintypes as w
import sys

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding='utf-8')
    except Exception:
        pass
import collections

k32 = ctypes.WinDLL('kernel32', use_last_error=True)
PROCESS_QUERY_INFORMATION = 0x0400
PROCESS_VM_READ = 0x0010
MEM_COMMIT = 0x1000
MEM_PRIVATE = 0x20000
PAGE_READWRITE = 0x04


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


def sample(h, addr, n=64):
    buf = (ctypes.c_char * n)()
    got = ctypes.c_size_t(0)
    ok = k32.ReadProcessMemory(h, ctypes.c_void_p(addr),
                               ctypes.byref(buf), n, ctypes.byref(got))
    if not ok:
        return None
    return bytes(buf[:got.value])


def classify(h, base, size):
    """采样区块头/中部/尾，粗略判定内容性质。"""
    probes = []
    for off in (0, size // 4, size // 2, size - 64):
        if off < 0:
            continue
        s = sample(h, base + off)
        if s is None:
            continue
        probes.append(s)
    if not probes:
        return 'unreadable'
    zeros = sum(1 for p in probes if p.count(0) == len(p))
    if zeros == len(probes):
        return 'all-zero'
    # ASCII 特征：堆块里常见
    printable = 0
    total = 0
    for p in probes:
        for byte in p:
            total += 1
            if 32 <= byte < 127:
                printable += 1
    ratio = printable / total if total else 0
    if ratio > 0.85:
        return 'text-ish(%.0f%%)' % (ratio * 100)
    if ratio > 0.3:
        return 'mixed(%.0f%%)' % (ratio * 100)
    return 'binary(%.0f%%)' % (ratio * 100)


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
        addr = 0
        rows = []
        while addr < 0x7FFFFFFFFFFF:
            mbi = MBI()
            r = k32.VirtualQueryEx(h, ctypes.c_void_p(addr),
                                   ctypes.byref(mbi), ctypes.sizeof(mbi))
            if not r or mbi.RegionSize == 0:
                break  # TLS-137: query failed; do not crawl on

            if (mbi.State == MEM_COMMIT and mbi.Type == MEM_PRIVATE
                    and mbi.Protect == PAGE_READWRITE
                    and mbi.RegionSize >= 20 * 1048576):
                rows.append((mbi.RegionSize, mbi.BaseAddress))
            _next = mbi.BaseAddress + mbi.RegionSize
            if _next <= addr:
                break  # TLS-137: non-monotonic address
            addr = _next
        print('=== PRIVATE RW >=20MB: content classification ===')
        print('%12s %8s  %s' % ('base', 'MB', 'content'))
        agg = collections.Counter()
        for size, base in sorted(rows, key=lambda r: -r[0]):
            kind = classify(h, base, size)
            agg[kind.split('(')[0]] += size
            print('%#012x %8.1f  %s' % (base, size / 1048576, kind))
        print()
        print('=== aggregate ===')
        for k, v in agg.most_common():
            print('  %-10s %8.1f MB' % (k, v / 1048576))
    finally:
        k32.CloseHandle(h)
    return 0


if __name__ == '__main__':
    sys.exit(main())
