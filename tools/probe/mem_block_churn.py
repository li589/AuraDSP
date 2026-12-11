"""连续采样大块地址集合，判断是否存在持续新建（泄漏/未复用）。

在目标暂停/运行的多个时刻抓取 >=15MB 的 PRIVATE RW 块基址，
比对集合差异：新增且旧的不消失 = 泄漏；地址复用 = 正常池化。
"""
import ctypes
import ctypes.wintypes as w
import sys

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding='utf-8')
    except Exception:
        pass
import time
import json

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


def snapshot(pid, threshold_mb=15):
    h = k32.OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, False, pid)
    if not h:
        return None, None
    k32.VirtualQueryEx.restype = ctypes.c_size_t
    k32.VirtualQueryEx.argtypes = [w.HANDLE, ctypes.c_void_p,
                                   ctypes.POINTER(MBI), ctypes.c_size_t]
    try:
        blocks = {}
        addr = 0
        while addr < 0x7FFFFFFFFFFF:
            m = MBI()
            r = k32.VirtualQueryEx(h, ctypes.c_void_p(addr),
                                   ctypes.byref(m), ctypes.sizeof(m))
            if not r or m.RegionSize == 0:
                break  # TLS-137: query failed; do not crawl on

            if (m.State == MEM_COMMIT and m.Type == MEM_PRIVATE
                    and m.Protect == PAGE_READWRITE
                    and m.RegionSize >= threshold_mb * 1048576):
                blocks[m.BaseAddress] = m.RegionSize
            _next = m.BaseAddress + m.RegionSize
            if _next <= addr:
                break  # TLS-137: non-monotonic address
            addr = _next
        return blocks, h
    finally:
        k32.CloseHandle(h)


def main():
    pid = int(sys.argv[1])
    rounds = int(sys.argv[2]) if len(sys.argv) > 2 else 3
    interval = float(sys.argv[3]) if len(sys.argv) > 3 else 5.0

    prev = None
    for i in range(rounds):
        blocks, _ = snapshot(pid)
        if blocks is None:
            print('Process lost')
            return 1
        n = len(blocks)
        total = sum(blocks.values()) / 1048576
        print('--- sample %d: %d blocks >=15MB, total %.1f MB'
              % (i, n, total))
        if prev is not None:
            added = set(blocks) - set(prev)
            removed = set(prev) - set(blocks)
            add_mb = sum(blocks[a] for a in added) / 1048576
            rm_mb = sum(prev[a] for a in removed) / 1048576
            print('    added=%d (%.1f MB)  removed=%d (%.1f MB)  net=%+.1f MB'
                  % (len(added), add_mb, len(removed), rm_mb, add_mb - rm_mb))
            if added:
                print('    NEW bases: %s' %
                      ', '.join('%#x(%.0fMB)' % (a, blocks[a] / 1048576)
                                for a in sorted(added)[:8]))
        prev = blocks
        if i + 1 < rounds:
            time.sleep(interval)
    return 0


if __name__ == '__main__':
    sys.exit(main())
