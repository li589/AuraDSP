"""在目标暂停时统计图形相关句柄与堆分配，定位离屏层数量。

暂停态下数据静止，适合做快照对照。
"""
import ctypes
import ctypes.wintypes as w
import collections
import sys

# TLS-01: pin UTF-8 so Chinese status output cannot crash on
# cp1252/GBK consoles.
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

k32 = ctypes.WinDLL('kernel32', use_last_error=True)
gdi32 = ctypes.WinDLL('gdi32', use_last_error=True)
user32 = ctypes.WinDLL('user32', use_last_error=True)

PROCESS_QUERY_INFORMATION = 0x0400

GR_GDIOBJECTS = 0
GR_USEROBJECTS = 1


def main():
    pid = int(sys.argv[1])
    h = k32.OpenProcess(PROCESS_QUERY_INFORMATION, False, pid)
    if not h:
        print('OpenProcess failed err=%d' % ctypes.get_last_error())
        return 1
    try:
        gdi = user32.GetGuiResources(h, GR_GDIOBJECTS)
        usr = user32.GetGuiResources(h, GR_USEROBJECTS)
        print('=== GUI RESOURCES ===')
        print('  GDI objects = %d' % gdi)
        print('  USER objects = %d' % usr)

        # 堆统计：默认进程堆 + 私有堆
        print()
        print('=== PROCESS HEAPS ===')
        # GetProcessHeaps
        k32.GetProcessHeaps.restype = w.DWORD
        arr = (ctypes.c_void_p * 64)()
        cnt = k32.GetProcessHeaps(64, arr)
        print('  heap count = %d' % cnt)
    finally:
        k32.CloseHandle(h)
    return 0


if __name__ == '__main__':
    sys.exit(main())
