import ctypes
import ctypes.wintypes as wt
import os
import sys
import time
from PIL import ImageGrab

# T15（2026-12-17 测试门禁复审 finding-3）：本脚本尚未迁移到 ui_test_kit 的
# 会话隔离/所有权模型——仍会按映像名 Stop-Process（波及用户实例）、以最大化
# 窗口坐标点击。在按新 kit 重新标定并迁移前默认禁止运行；手工调试请显式设
# AURADSP_UI_ALLOW_LEGACY=1（属自担风险）。默认 runner 已不再登记它。
if os.environ.get("AURADSP_UI_ALLOW_LEGACY") != "1":
    print("SKIP（未迁移的旧 UI 用例：会全局杀进程/复用用户窗口；"
          "手工运行请设 AURADSP_UI_ALLOW_LEGACY=1）")
    sys.exit(2)

try:
    ctypes.windll.shcore.SetProcessDpiAwareness(2)
except OSError:
    pass

user32 = ctypes.windll.user32
kernel32 = ctypes.windll.kernel32
EP = ctypes.WINFUNCTYPE(ctypes.c_bool, wt.HWND, wt.LPARAM)

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "docs", "ui-redesign")
os.makedirs(OUT, exist_ok=True)

APP_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "app", "auradsp_app", "build",
                       "windows", "x64", "runner", "Release")
APP_EXE = os.path.join(APP_DIR, "auradsp_app.exe")

_h_desktop = None


class STARTUPINFO(ctypes.Structure):
    _fields_ = [
        ('cb', wt.DWORD), ('lpReserved', wt.LPWSTR), ('lpDesktop', wt.LPWSTR),
        ('lpTitle', wt.LPWSTR), ('dwX', wt.DWORD), ('dwY', wt.DWORD),
        ('dwXSize', wt.DWORD), ('dwYSize', wt.DWORD), ('dwXCountChars', wt.DWORD),
        ('dwYCountChars', wt.DWORD), ('dwFillAttribute', wt.DWORD),
        ('dwFlags', wt.DWORD), ('wShowWindow', wt.WORD), ('cbReserved2', wt.WORD),
        ('lpReserved2', ctypes.c_void_p), ('hStdInput', wt.HANDLE),
        ('hStdOutput', wt.HANDLE), ('hStdError', wt.HANDLE)
    ]


class PROCESS_INFORMATION(ctypes.Structure):
    _fields_ = [
        ('hProcess', wt.HANDLE), ('hThread', wt.HANDLE),
        ('dwProcessId', wt.DWORD), ('dwThreadId', wt.DWORD)
    ]


def switch_to_default_desktop():
    global _h_desktop
    if not _h_desktop:
        _h_desktop = user32.OpenDesktopW("Default", 0, False, 0x01FF)
    if _h_desktop:
        user32.SetThreadDesktop(_h_desktop)
    return _h_desktop


def find_auradsp():
    h_desk = switch_to_default_desktop()
    target = {"hwnd": None}

    def cb(hwnd, _):
        b = ctypes.create_unicode_buffer(128)
        user32.GetWindowTextW(hwnd, b, 128)
        if b.value == "AuraDSP" and user32.IsWindowVisible(hwnd):
            target["hwnd"] = hwnd
            return False
        return True

    user32.EnumDesktopWindows(h_desk, EP(cb), 0)
    return target["hwnd"]


def kill_auradsp():
    os.system("powershell -Command \"Get-Process auradsp_app -ErrorAction SilentlyContinue | Stop-Process -Force\"")
    time.sleep(0.5)


def ensure_running():
    hwnd = find_auradsp()
    if hwnd:
        return hwnd
    print(f"==> Launching AuraDSP on Default desktop: {APP_EXE}")
    si = STARTUPINFO()
    si.cb = ctypes.sizeof(STARTUPINFO)
    si.lpDesktop = "WinSta0\\Default"
    pi = PROCESS_INFORMATION()
    ok = kernel32.CreateProcessW(
        APP_EXE, None, None, None, False, 0, None, APP_DIR,
        ctypes.byref(si), ctypes.byref(pi)
    )
    if not ok:
        print("CreateProcessW failed. Error code:", kernel32.GetLastError())
        return None
    for _ in range(30):
        time.sleep(0.3)
        hwnd = find_auradsp()
        if hwnd:
            return hwnd
    return None


def ensure_foreground(hwnd):
    """置顶前置激活保证"""
    switch_to_default_desktop()
    user32.ShowWindow(hwnd, 9)  # SW_RESTORE
    user32.SetWindowPos(hwnd, -1, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0040)
    user32.SetForegroundWindow(hwnd)
    time.sleep(0.08)
    user32.SetWindowPos(hwnd, -2, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0040)
    time.sleep(0.08)


def safe_click(hwnd, x, y):
    ensure_foreground(hwnd)
    user32.SetCursorPos(int(x), int(y))
    time.sleep(0.06)
    user32.mouse_event(0x0002, 0, 0, 0, 0)
    user32.mouse_event(0x0004, 0, 0, 0, 0)
    time.sleep(0.35)


def safe_drag(hwnd, x0, y0, x1, y1):
    ensure_foreground(hwnd)
    user32.SetCursorPos(int(x0), int(y0))
    time.sleep(0.06)
    user32.mouse_event(0x0002, 0, 0, 0, 0)
    time.sleep(0.06)
    steps = 20
    for i in range(1, steps + 1):
        cur_x = x0 + (x1 - x0) * i / steps
        cur_y = y0 + (y1 - y0) * i / steps
        user32.SetCursorPos(int(cur_x), int(cur_y))
        time.sleep(0.02)
    user32.mouse_event(0x0004, 0, 0, 0, 0)
    time.sleep(0.4)


FAILURES = []


def check(cond, msg):
    print(("[PASS] " if cond else "[FAIL] ") + msg)
    if not cond:
        FAILURES.append(msg)
    return cond


def capture_screen(hwnd, filename):
    """截图并校验落盘；失败记 failure 返回 None（不再静默继续假绿）。"""
    ensure_foreground(hwnd)
    try:
        switch_to_default_desktop()
        img = ImageGrab.grab()
        path = os.path.join(OUT, filename)
        img.save(path)
    except Exception as e:
        check(False, "截图 %s 失败: %s" % (filename, e))
        return None
    check(os.path.isfile(path) and os.path.getsize(path) > 0,
          "截图落盘非空: %s" % path)
    print(f"  -> Screenshot saved: {path}")
    return img


def diff_pixels(img_a, img_b):
    if img_a is None or img_b is None:
        return None
    if img_a.size != img_b.size:
        return -1
    a = img_a.convert("L").tobytes()
    b = img_b.convert("L").tobytes()
    return sum(1 for x, y in zip(a, b) if abs(x - y) > 15)


def check_differ(img_a, img_b, label, min_diff=200):
    d = diff_pixels(img_a, img_b)
    check(d is not None and d >= min_diff,
          "%s 画面差分 %s >= %d（控件确有响应）" % (label, d, min_diff))


def main():
    print("=== [M3.5-c UI Verification] Chain Page Meter & Bypass ===")
    kill_auradsp()
    hwnd = ensure_running()
    if not hwnd:
        print("ERROR: Failed to launch or locate AuraDSP window.")
        return 1

    try:
        print(f"==> Located AuraDSP window (HWND={hwnd})")
        ensure_foreground(hwnd)
        time.sleep(1.0)

        # 1. 点击左侧导航栏切换至【处理链】页 (第 5 项，索引 4，坐标 x=100, y=465)
        print("\n[Step 1] Switch to Chain page...")
        img_home = capture_screen(hwnd, "29-chain-before-nav.png")
        safe_click(hwnd, 100, 465)
        time.sleep(1.2)

        # 2. 截取初始处理链画面 (12 个 stage 电平表槽位与旁路胶囊)
        print("\n[Step 2] Capture initial chain state with per-stage meters...")
        img_initial = capture_screen(hwnd, "30-chain-initial.png")
        check_differ(img_home, img_initial, "导航到处理链页前后")

        # 3. 切换第 3 项低音增强的旁路/启用胶囊 (坐标 x=1800, y=640)
        print("\n[Step 3] Toggle stage 3 (Bass Boost) bypass capsule to Enable...")
        safe_click(hwnd, 1800, 640)
        time.sleep(0.6)
        img_toggled = capture_screen(hwnd, "31-chain-toggled-bypass.png")
        check_differ(img_initial, img_toggled, "旁路胶囊切换前后",
                     min_diff=50)

        # 4. 模拟拖拽重新排序 (将第一个节点的拖拽手柄 x=460, y=520 向下拖拽到第三个位置 y=640)
        print("\n[Step 4] Reorder stages via drag handle...")
        safe_drag(hwnd, 460, 520, 460, 640)
        time.sleep(0.6)
        img_reordered = capture_screen(hwnd, "32-chain-reordered.png")
        check_differ(img_toggled, img_reordered, "拖拽重排前后")

        # 5. 点击右上角【恢复默认】顺序 (芯片坐标 x=1920, y=350)
        print("\n[Step 5] Reset order to default...")
        safe_click(hwnd, 1920, 350)
        time.sleep(0.6)
        img_reset = capture_screen(hwnd, "33-chain-reset.png")
        check_differ(img_reordered, img_reset, "恢复默认顺序前后")
    finally:
        kill_auradsp()

    if FAILURES:
        print("\n[FAIL] Chain meter & bypass UI flow FAILED (%d): %s"
              % (len(FAILURES), FAILURES))
        return 1
    print("\n[PASS] Chain meter & bypass UI flow verification complete!")
    return 0

if __name__ == "__main__":
    sys.exit(main())
