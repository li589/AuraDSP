"""ui_test_kit.py — AuraDSP UI 自动化测试核心统一基建库

经验沉淀与设计规范：
1. DPI 缩放强制感知：启动前调用 SetProcessDpiAwareness(2)，彻底规避 125%/150% 物理坐标漂移；
2. 桌面会话隔离保护：主动切入 WinSta0\\Default 桌面，确保 CI/沙箱/后台执行时 Windows API 正常派发；
3. 进程所有权与单例安全：每个用例自己启动进程、记录句柄/PID（Windows Job
   对象兜底），只清理自己启动的进程树，绝不按映像名全局杀；启动后校验窗口
   属于本进程，不接管用户已有实例；
4. 几何归一化标准：统一固定画布为 1400x900 像素，坐标系稳定可预测；
5. 语义化导航协议：支持 navigate_to("effects"|"chain"|"plugins"|"liveprog"|"settings")，屏蔽硬编码物理坐标；
6. 控件交互安全：提供 click, double_click, drag, scroll 以及带双重截屏比对的 assert_images_differ；
7. 上下文管理器支持：`with AuraAppSession(...) as app:`；
8. 运行级数据隔离（T15，2026-12-17 测试门禁复审 finding-2/3）：runner 建一个
   临时运行根，每个会话再建独立数据子根（APPDATA/LOCALAPPDATA/TEMP 全量重定向），
   用例之间互不污染、也绝不触碰真实用户配置；会话退出后文件保留在子根里供
   断言，由 runner 统一清理；
9. 退出与快照契约：会话退出走 WM_CLOSE + 等真实进程退出（测试 profile 预置
   closeToTray=false，避免托盘只隐藏窗口），随后 `snapshot_state()` 读取**本次
   运行产物**；文件缺失/不可解析由用例显式判红，不做 `if exists` 放行。
"""

import atexit
import ctypes
import ctypes.wintypes as wt
import json
import os
import shutil
import subprocess
import tempfile
import time
import uuid
from PIL import Image, ImageChops, ImageGrab


def _SCRATCH():
    """像素反查用的临时落盘路径（capture 需要真实路径才能截图）。"""
    return os.path.join(tempfile.gettempdir(), 'auradsp_ui_scratch.png')

try:
    ctypes.windll.shcore.SetProcessDpiAwareness(2)
except Exception:
    pass

user32 = ctypes.windll.user32
kernel32 = ctypes.windll.kernel32
psapi = ctypes.windll.psapi
gdi32 = ctypes.windll.gdi32
EP = ctypes.WINFUNCTYPE(ctypes.c_bool, wt.HWND, wt.LPARAM)

APP_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "app", "auradsp_app", "build",
                       "windows", "x64", "runner", "Release")
APP_EXE = os.path.join(APP_DIR, "auradsp_app.exe")

# ---------------------------------------------------------------------------
# 运行级隔离根（T15，finding-2/3）
#   * runner 建根并通过 env 传给每个 UI 子进程；子脚本若未收到则自建（standalone）；
#   * 根内 Roaming/Local/Temp 分别重定向 APPDATA/LOCALAPPDATA/TEMP/TMP；
#   * 每个 AuraAppSession 再在本根下建 session-<id> 子根，用例间零共享；
#   * 只清理本 runner/脚本拥有的根；收到外部 root 时由创建者清理。
# ---------------------------------------------------------------------------
RUN_ROOT_ENV = "AURADSP_UI_TEST_ROOT"
UI_TEST_INSTANCE_ENV = "AURADSP_UI_TEST_INSTANCE"

TEST_INSTANCE = os.environ.setdefault(
    UI_TEST_INSTANCE_ENV,
    f"{os.getpid()}_{uuid.uuid4().hex[:8]}",
)


def test_window_title(instance=None):
    """测试实例窗口标题（与 windows/runner/main.cpp 的契约一致）。"""
    return f"AuraDSP UI Test {instance or TEST_INSTANCE}"


def _ensure_layout(root):
    """确保隔离根下 APPDATA/LOCALAPPDATA/TEMP 目录就绪，返回路径三元组。"""
    roaming = os.path.join(root, "Roaming")
    local = os.path.join(root, "Local")
    temp = os.path.join(root, "Temp")
    for d in (roaming, local, temp):
        os.makedirs(d, exist_ok=True)
    return roaming, local, temp


def child_env(root=None, instance=None):
    """构造传给 UI 子进程 / App 的隔离环境（不修改当前进程）。"""
    root = root or run_root()
    instance = instance or TEST_INSTANCE
    roaming, local, temp = _ensure_layout(root)
    env = os.environ.copy()
    env.update({
        "APPDATA": roaming,
        "LOCALAPPDATA": local,
        "TEMP": temp,
        "TMP": temp,
        RUN_ROOT_ENV: root,
        "AURADSP_UI_TEST_APPDATA": roaming,
        UI_TEST_INSTANCE_ENV: instance,
    })
    return env


_RUN_ROOT = os.environ.get(RUN_ROOT_ENV, "")
_OWNS_RUN_ROOT = not _RUN_ROOT
if _OWNS_RUN_ROOT:
    _RUN_ROOT = tempfile.mkdtemp(prefix=f"auradsp_ui_run_{TEST_INSTANCE}_")
    # standalone 运行：本进程与它拉起的 App 都必须落在隔离根内。
    os.environ.update({
        k: v for k, v in child_env(_RUN_ROOT, TEST_INSTANCE).items()
        if k in ("APPDATA", "LOCALAPPDATA", "TEMP", "TMP", RUN_ROOT_ENV,
                 "AURADSP_UI_TEST_APPDATA")
    })
    os.environ.setdefault(UI_TEST_INSTANCE_ENV, TEST_INSTANCE)


def run_root():
    """本轮 UI 运行的隔离数据根（runner 与子脚本共享）。"""
    return _RUN_ROOT


def cleanup_run_root(root=None):
    """清理隔离根；runner 全部子进程结束后调用（拥有者才该调用）。"""
    target = root or _RUN_ROOT
    if not target or not os.path.isdir(target):
        return
    for _ in range(3):
        try:
            shutil.rmtree(target)
            return
        except OSError:
            time.sleep(0.2)
    print(f"[ui_test_kit] 警告：隔离根未能完全清理: {target}")


if _OWNS_RUN_ROOT:
    atexit.register(cleanup_run_root)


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


class WindowGeometry:
    def __init__(self, hwnd):
        self.hwnd = hwnd
        self.rect = wt.RECT()
        self.refresh()

    def refresh(self):
        user32.GetWindowRect(self.hwnd, ctypes.byref(self.rect))
        self.left = self.rect.left
        self.top = self.rect.top
        self.right = self.rect.right
        self.bottom = self.rect.bottom
        self.width = self.right - self.left
        self.height = self.bottom - self.top


def switch_to_default_desktop():
    h_desk = user32.OpenDesktopW("Default", 0, False, 0x01FF)
    if h_desk:
        user32.SetThreadDesktop(h_desk)
    return h_desk


def terminate_process(pid, timeout=5.0):
    """只结束指定 PID；打开句柄失败时也只按该 PID 杀进程树，绝不按映像名。"""
    if not pid:
        return
    handle = kernel32.OpenProcess(0x0001 | 0x0010, False, pid)  # TERMINATE|SYNCHRONIZE
    if handle:
        try:
            kernel32.TerminateProcess(handle, 1)
            kernel32.WaitForSingleObject(handle, int(timeout * 1000))
        finally:
            kernel32.CloseHandle(handle)
        return
    subprocess.run(["taskkill", "/F", "/T", "/PID", str(pid)],
               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
               check=False)


def window_pid(hwnd):
    pid = wt.DWORD()
    user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
    return pid.value if hwnd else 0


def close_test_window(hwnd, pid=None):
    """优雅关闭测试窗口，必要时只终止它所属的测试进程。"""
    if hwnd and user32.IsWindow(hwnd):
        user32.PostMessageW(hwnd, 0x0010, 0, 0)  # WM_CLOSE
        deadline = time.time() + 3.0
        while time.time() < deadline and user32.IsWindow(hwnd):
            time.sleep(0.1)
    if pid and (not hwnd or user32.IsWindow(hwnd)):
        terminate_process(pid)


def find_auradsp(instance=None):
    """按本测试实例的精确标题找窗口；不会命中其他实例或用户生产窗口。"""
    h_desk = switch_to_default_desktop()
    target = {"hwnd": None}
    title = test_window_title(instance)

    def cb(hwnd, _):
        if user32.IsWindowVisible(hwnd):
            length = user32.GetWindowTextLengthW(hwnd)
            b = ctypes.create_unicode_buffer(length + 1)
            user32.GetWindowTextW(hwnd, b, length + 1)
            if b.value == title:
                target["hwnd"] = hwnd
                return False
        return True

    user32.EnumDesktopWindows(h_desk, EP(cb), 0)
    return target["hwnd"]


def ensure_foreground(hwnd):
    """把 hwnd 提到前台，并**复核**它真的成了前台窗口。

    为什么必须复核：Windows 有「前台锁」——后台进程调 SetForegroundWindow
    会被系统直接拒绝，函数返回 FALSE 而不报错。实测本机 IDE 常驻前台时，
    SetForegroundWindow 完全无效，于是应用的**第一次点击被 IDE 吃掉**，
    UI 用例表现为「点空也不报错、断言拿到 0 像素差异」——最难查的一类假失败。

    绕过办法（标准做法）：AttachThreadInput 把当前线程临时挂到前台窗口
    的输入队列上，借它的权限完成置前；随后用 GetForegroundWindow 复核，
    不成功就再试几轮（BringWindowToTop + SetForegroundWindow）。
    """
    switch_to_default_desktop()
    fg = user32.GetForegroundWindow()
    cur_tid = kernel32.GetCurrentThreadId()
    fg_tid = None
    attached = False
    if fg and fg != hwnd:
        fg_tid = user32.GetWindowThreadProcessId(fg, None)
        if fg_tid and fg_tid != cur_tid:
            user32.AttachThreadInput(cur_tid, fg_tid, True)
            attached = True
    try:
        user32.ShowWindow(hwnd, 9)  # SW_RESTORE
        user32.SetWindowPos(hwnd, -1, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0040)
        user32.SetForegroundWindow(hwnd)
        time.sleep(0.06)
        user32.SetWindowPos(hwnd, -2, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0040)
        time.sleep(0.06)
        for _ in range(4):
            if user32.GetForegroundWindow() == hwnd:
                break
            user32.BringWindowToTop(hwnd)
            user32.SetForegroundWindow(hwnd)
            time.sleep(0.08)
    finally:
        if attached:
            user32.AttachThreadInput(cur_tid, fg_tid, False)


# --- 进程所有权：Windows Job 对象（KILL_ON_JOB_CLOSE） --------------------
CREATE_SUSPENDED = 0x00000004
JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE = 0x00002000
JOB_OBJECT_EXTENDED_LIMIT_INFORMATION = 9


class _JOB_BASIC_LIMIT(ctypes.Structure):
    _fields_ = [
        ('PerProcessUserTimeLimit', ctypes.c_int64),
        ('PerJobUserTimeLimit', ctypes.c_int64),
        ('LimitFlags', ctypes.c_uint32),
        ('MinimumWorkingSetSize', ctypes.c_size_t),
        ('MaximumWorkingSetSize', ctypes.c_size_t),
        ('ActiveProcessLimit', ctypes.c_uint32),
        ('Affinity', ctypes.c_size_t),
        ('PriorityClass', ctypes.c_uint32),
        ('SchedulingClass', ctypes.c_uint32),
    ]


class _IO_COUNTERS(ctypes.Structure):
    _fields_ = [
        ('ReadOperationCount', ctypes.c_uint64),
        ('WriteOperationCount', ctypes.c_uint64),
        ('OtherOperationCount', ctypes.c_uint64),
        ('ReadTransferCount', ctypes.c_uint64),
        ('WriteTransferCount', ctypes.c_uint64),
        ('OtherTransferCount', ctypes.c_uint64),
    ]


class _JOB_EXTENDED_LIMIT(ctypes.Structure):
    _fields_ = [
        ('BasicLimitInformation', _JOB_BASIC_LIMIT),
        ('IoInfo', _IO_COUNTERS),
        ('ProcessMemoryLimit', ctypes.c_size_t),
        ('JobMemoryLimit', ctypes.c_size_t),
        ('PeakProcessMemoryUsed', ctypes.c_size_t),
        ('PeakJobMemoryUsed', ctypes.c_size_t),
    ]


def _create_kill_on_close_job(hprocess):
    """把测试 App 放进 Kill-on-close Job，异常/强杀时连带回收其子进程。

    失败（无权限/已被别处纳入 job）返回 None，调用方回退到按 PID 树终止——
    仍绝不按映像名全局杀。
    """
    try:
        job = kernel32.CreateJobObjectW(None, None)
        if not job:
            return None
        info = _JOB_EXTENDED_LIMIT()
        info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        ok = kernel32.SetInformationJobObject(
            job, JOB_OBJECT_EXTENDED_LIMIT_INFORMATION,
            ctypes.byref(info), ctypes.sizeof(info))
        if not ok:
            kernel32.CloseHandle(job)
            return None
        if not kernel32.AssignProcessToJobObject(job, hprocess):
            kernel32.CloseHandle(job)
            return None
        return job
    except Exception:  # noqa: BLE001
        return None


class AuraAppSession:
    """AuraDSP 自动化测试统一上下文管理器（T15 所有权 + 会话级数据隔离）。

    生命周期：
      * __enter__：在本轮隔离根下建 session 子根（预置 closeToTray=false），
        以独立实例名/互斥量启动 App，校验窗口 PID 属于自己，归一化窗口；
      * __exit__：WM_CLOSE → 等进程真实退出 → 读取本次产物快照 → 释放
        Job/句柄；未退出则只杀自己的进程树（Job 或 PID，绝不按映像名）。
    用例断言使用 `app.snapshot_state()`（appdata_dir 下 config/session 的
    存在性、原文与解析结果），不再用退出后的磁盘重读 + `if exists` 放行。
    """
    STATE_FILES = ('config.json', 'session_state.json')
    APP_DIR_NAME = 'AuraDSP'

    def __init__(self, width=1400, height=900, clean_start=True, title=None,
                 instance=None, exit_timeout=20.0):
        self.width = width
        self.height = height
        self.clean_start = clean_start  # 兼容旧签名；隔离根天然干净启动
        self.instance = instance or f"{TEST_INSTANCE}-{uuid.uuid4().hex[:6]}"
        self.title = title or test_window_title(self.instance)
        self.data_root = os.path.join(
            run_root(), f"session-{uuid.uuid4().hex[:8]}")
        self.child_env = child_env(self.data_root, self.instance)
        self.hwnd = None
        self.geom = None
        self.pid = None
        self.job = None
        self._hprocess = None
        self.exit_code = None
        self.graceful = False
        self.state = None
        self._closed = False
        self._prepare_profile()

    # --- 会话数据根 -----------------------------------------------------
    def appdata_dir(self):
        """本会话的 %APPDATA%\\AuraDSP（只在本会话隔离根内）。"""
        return os.path.join(self.data_root, 'Roaming', self.APP_DIR_NAME)

    def _prepare_profile(self):
        """建会话数据根并预置关闭行为：测试实例关窗即退出，不隐藏到托盘。"""
        _ensure_layout(self.data_root)
        base = self.appdata_dir()
        os.makedirs(base, exist_ok=True)
        cfg = os.path.join(base, 'config.json')
        if not os.path.isfile(cfg):
            with open(cfg, 'w', encoding='utf-8') as f:
                json.dump({'version': 4, 'ui': {'closeToTray': False}}, f)

    def snapshot_state(self):
        """读取本会话产物：存在性 + 原文 + 解析结果（缺失不掩盖）。"""
        snap = {}
        base = self.appdata_dir()
        for name in self.STATE_FILES:
            path = os.path.join(base, name)
            item = {'path': path, 'exists': os.path.isfile(path)}
            if item['exists']:
                try:
                    with open(path, 'r', encoding='utf-8') as f:
                        item['text'] = f.read()
                    item['json'] = json.loads(item['text'])
                except (OSError, ValueError) as e:
                    item['error'] = str(e)
            snap[name] = item
        return snap

    # --- 启停 ------------------------------------------------------------
    def _spawn(self):
        print(f"[{self.title}] 启动 AuraDSP: {APP_EXE}")
        si = STARTUPINFO()
        si.cb = ctypes.sizeof(STARTUPINFO)
        si.lpDesktop = "WinSta0\\Default"
        pi = PROCESS_INFORMATION()
        keys = ('APPDATA', 'LOCALAPPDATA', 'TEMP', 'TMP', RUN_ROOT_ENV,
                'AURADSP_UI_TEST_APPDATA', UI_TEST_INSTANCE_ENV)
        saved = {k: os.environ.get(k) for k in keys}
        os.environ.update({k: self.child_env[k] for k in keys
                           if k in self.child_env})
        try:
            ok = kernel32.CreateProcessW(
                APP_EXE, None, None, None, False, CREATE_SUSPENDED, None,
                APP_DIR, ctypes.byref(si), ctypes.byref(pi))
        finally:
            for k, v in saved.items():
                if v is None:
                    os.environ.pop(k, None)
                else:
                    os.environ[k] = v
        if not ok:
            raise RuntimeError(
                f"CreateProcessW 失败，错误码: {kernel32.GetLastError()}")
        self._hprocess = pi.hProcess
        self.pid = pi.dwProcessId
        self.job = _create_kill_on_close_job(pi.hProcess)
        kernel32.ResumeThread(pi.hThread)
        kernel32.CloseHandle(pi.hThread)

    def _wait_window(self, timeout=12.0):
        deadline = time.time() + timeout
        while time.time() < deadline:
            hwnd = find_auradsp(self.instance)
            if hwnd:
                return hwnd
            time.sleep(0.3)
        return None

    def __enter__(self):
        try:
            self._spawn()
            hwnd = self._wait_window()
            if not hwnd:
                raise RuntimeError("未能定位本次测试实例窗口（超时）")
            if window_pid(hwnd) != self.pid:
                raise RuntimeError(
                    "窗口 PID 不属于本测试进程，拒绝接管其他实例/用户窗口")
            self.hwnd = hwnd
            self.geom = WindowGeometry(hwnd)
            ensure_foreground(self.hwnd)
            user32.MoveWindow(self.hwnd, 80, 50, self.width, self.height, True)
            time.sleep(0.5)
            ensure_foreground(self.hwnd)
            self.geom.refresh()
            print(f"[{self.title}] 窗口就绪: HWND=0x{self.hwnd:X}, "
                  f"尺寸={self.geom.width}x{self.geom.height}")
            return self
        except BaseException:
            self.close()
            raise

    def _wait_exit(self, timeout):
        if not self._hprocess:
            return True
        ms = max(0, int(timeout * 1000))
        return kernel32.WaitForSingleObject(self._hprocess, ms) == 0

    def _read_exit_code(self):
        if not self._hprocess:
            return None
        code = wt.DWORD()
        if kernel32.GetExitCodeProcess(self._hprocess, ctypes.byref(code)):
            return int(code.value)
        return None

    def _kill_owned(self):
        """只终止本会话自己的进程树（Job 优先，其次 PID 树）。"""
        if self.job:
            kernel32.CloseHandle(self.job)
            self.job = None
        elif self.pid:
            subprocess.run(
                ["taskkill", "/PID", str(self.pid), "/T", "/F"],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                check=False)
        self._wait_exit(5.0)

    def _release_handles(self):
        if self.job:
            kernel32.CloseHandle(self.job)
            self.job = None
        if self._hprocess:
            kernel32.CloseHandle(self._hprocess)
            self._hprocess = None

    def close(self):
        """优雅关闭（WM_CLOSE）并快照本次产物；幂等。"""
        if self._closed:
            return self.state
        self._closed = True
        try:
            if self.hwnd and user32.IsWindow(self.hwnd):
                print(f"[{self.title}] 测试结束，发送 WM_CLOSE 并等待退出...")
                user32.PostMessageW(self.hwnd, 0x0010, 0, 0)
                exited = self._wait_exit(self.exit_timeout)
            else:
                exited = self._wait_exit(0)
            if not exited:
                print(f"[{self.title}] 未在 {self.exit_timeout}s 内退出，"
                      "终止本次测试进程树")
                self._kill_owned()
            self.exit_code = self._read_exit_code()
            self.graceful = bool(exited and self.exit_code == 0)
            self.state = self.snapshot_state()
        finally:
            self._release_handles()
        return self.state

    def __exit__(self, exc_type, exc_val, exc_tb):
        self.close()
        if exc_type is None and not self.graceful:
            raise RuntimeError(
                f"[{self.title}] 退出不优雅：exit_code={self.exit_code}")
        return False

    def navigate_to(self, page_name: str, delay=0.5):
        """语义化导航到指定页面"""
        # 1400x900 画布标准下的导航条相对坐标
        nav_coords = {
            "home": (90, 201),
            "effects": (90, 267),
            "liveprog": (90, 332),
            "plugins": (90, 399),
            "chain": (90, 465),
            "visualizer": (90, 531),
            "settings": (1360, 28),  # 顶栏右上角设置齿轮
        }
        name_lower = page_name.lower()
        if name_lower not in nav_coords:
            raise ValueError(f"未知的导航目标: {page_name}，支持: {list(nav_coords.keys())}")
        rx, ry = nav_coords[name_lower]
        self.click(rx, ry, delay=delay)

    def click(self, rel_x: int, rel_y: int, delay=0.25):
        """点击窗口相对坐标 (rel_x, rel_y)"""
        ensure_foreground(self.hwnd)
        self.geom.refresh()
        abs_x = self.geom.left + int(rel_x)
        abs_y = self.geom.top + int(rel_y)
        user32.SetCursorPos(abs_x, abs_y)
        time.sleep(0.05)
        user32.mouse_event(0x0002, 0, 0, 0, 0)  # LEFTDOWN
        time.sleep(0.05)
        user32.mouse_event(0x0004, 0, 0, 0, 0)  # LEFTUP
        time.sleep(delay)

    def double_click(self, rel_x: int, rel_y: int, delay=0.3):
        """双击窗口相对坐标"""
        ensure_foreground(self.hwnd)
        self.geom.refresh()
        abs_x = self.geom.left + int(rel_x)
        abs_y = self.geom.top + int(rel_y)
        user32.SetCursorPos(abs_x, abs_y)
        time.sleep(0.05)
        user32.mouse_event(0x0002, 0, 0, 0, 0)
        user32.mouse_event(0x0004, 0, 0, 0, 0)
        time.sleep(0.05)
        user32.mouse_event(0x0002, 0, 0, 0, 0)
        user32.mouse_event(0x0004, 0, 0, 0, 0)
        time.sleep(delay)

    def drag(self, rel_x0: int, rel_x1: int, rel_y: int, steps=20, delay=0.3):
        """平滑横向拖拽"""
        ensure_foreground(self.hwnd)
        self.geom.refresh()
        y = self.geom.top + int(rel_y)
        x0 = self.geom.left + int(rel_x0)
        x1 = self.geom.left + int(rel_x1)
        user32.SetCursorPos(x0, y)
        time.sleep(0.08)
        user32.mouse_event(0x0002, 0, 0, 0, 0)
        time.sleep(0.05)
        for i in range(1, steps + 1):
            cur_x = x0 + (x1 - x0) * (i / steps)
            user32.SetCursorPos(int(cur_x), y)
            time.sleep(0.015)
        time.sleep(0.05)
        user32.mouse_event(0x0004, 0, 0, 0, 0)
        time.sleep(delay)

    def scroll(self, rel_x: int, rel_y: int, clicks: int = -5, delay=0.3):
        """滚轮。**符号约定极易踩坑**（已因此浪费多轮排查）：
        clicks > 0 → 向上滚（用于「回到顶部」）；clicks < 0 → 向下滚。
        Windows mouse_event(MOUSEEVENTF_WHEEL) 的 dwData 为正表示滚轮远离用户（即向上），
        故**想往下滚必须传负数**；传正数且已在顶部时完全无效果，
        很容易误判成「页面不可滚动」。
        """
        ensure_foreground(self.hwnd)
        self.geom.refresh()
        abs_x = self.geom.left + int(rel_x)
        abs_y = self.geom.top + int(rel_y)
        user32.SetCursorPos(abs_x, abs_y)
        time.sleep(0.05)
        user32.mouse_event(0x0800, 0, 0, int(clicks * 120), 0)
        time.sleep(delay)

    def capture(self, save_path: str, local_box=None):
        """高清截屏归档，自动建立父目录"""
        ensure_foreground(self.hwnd)
        self.geom.refresh()
        out_dir = os.path.dirname(os.path.abspath(save_path))
        os.makedirs(out_dir, exist_ok=True)

        if local_box is None:
            bbox = (self.geom.left, self.geom.top, self.geom.right, self.geom.bottom)
        else:
            bx0, by0, bx1, by1 = local_box
            bbox = (self.geom.left + bx0, self.geom.top + by0, self.geom.left + bx1, self.geom.top + by1)

        img = ImageGrab.grab(bbox=bbox)
        img.save(save_path)
        print(f"  [截图保存] -> {save_path} ({img.size[0]}x{img.size[1]})")
        return img

    def assert_images_differ(self, img_before, img_after, min_diff_pixels=20, label=""):
        """视觉差异严格断言"""
        diff = ImageChops.difference(img_before, img_after)
        stat = diff.convert("L").getdata()
        diff_count = sum(1 for p in stat if p > 15)
        if diff_count < min_diff_pixels:
            raise AssertionError(
                f"[{label}] 预期像素差分成立，但实测差异像素 {diff_count} < {min_diff_pixels}，控件可能未在响应态"
            )
        return diff_count

    # --- 像素反查：滑块 Thumb 定位 -------------------------------------------
    # 铁律：严禁盲写假坐标。滑块 Thumb 会随卡片开关状态与当前数值移动，
    # 硬编码 x 必然漂移（旧值 583 就因此落在轨道空白处，拖拽产生 0 差异）。
    # 在运行时从真实像素反查：accent 色的连通块里，轨道只有 ~4px 高，
    # 而 Thumb 是 ~13px 的圆 —— 按高度区分二者。
    ACCENT = (212, 255, 63)

    def _near(self, px, ref, tol=52):
        return (abs(px[0] - ref[0]) <= tol and abs(px[1] - ref[1]) <= tol
                and abs(px[2] - ref[2]) <= tol)

    def find_thumb(self, box, min_height=9):
        """在 box=(x0,y0,x1,y1)（窗口相对坐标）内定位滑块 Thumb 圆心。

        返回 (x, y)；找不到抛 AssertionError，绝不静默返回 None 让调用方
        继续用假坐标拖拽 —— 那只会得到 0 差异的假 PASS。
        """
        img = self.capture(_SCRATCH(), box)
        px = img.load()
        w, h = img.size
        cols = {}
        for x in range(w):
            run = 0
            best = 0
            for y in range(h):
                if self._near(px[x, y], self.ACCENT):
                    run += 1
                    best = max(best, run)
                else:
                    run = 0
            if best >= min_height:
                cols[x] = best
        if not cols:
            raise AssertionError(
                f"未能在 {box} 内定位到滑块 Thumb（accent 色块）；"
                "通常是控件未渲染、卡片开关未开，或 box 已随布局变化失效"
            )
        # 取纵向跨度最大的一簇，避免选中轨道上的细窄装饰块
        run_len = 0
        best_run = []
        for x in sorted(cols):
            if run_len == 0 or cols[x] >= 8:
                run_len += 1
                best_run.append(x)
            else:
                run_len = 1
                best_run = [x]
        center_x = int(sum(best_run) / len(best_run)) + box[0]
        y = self._thumb_row_y(px, cols, box)
        return (center_x, y)

    def find_card_switch(self, box, min_area=80):
        """在 box 内定位「卡片主开关」中心，返回 (x, y)。

        与滑块 Thumb 的区分：主开关是 ~19x20 / area>140 的实心 accent 方块，
        而滑块 Thumb 只有 ~13px 见方、面积远小于此。故取面积最大的 accent
        色块即为开关。严禁硬编码开关坐标 —— 卡片折叠/展开时 header 位置
        会整体平移，写死的 (x, y) 会点空，而只按颜色判断的 ensure_switch_on
        会「点空也不报错」，导致后续所有步骤建立在错误状态上。
        """
        img = self.capture(_SCRATCH(), box)
        px = img.load()
        w, h = img.size
        seen = [[False] * w for _ in range(h)]
        best = (0, 0, 0)  # (area, cx, cy)
        for y0 in range(h):
            for x0 in range(w):
                if seen[y0][x0] or not self._near(px[x0, y0], self.ACCENT):
                    continue
                stack = [(x0, y0)]
                seen[y0][x0] = True
                pts = []
                while stack:
                    x, y = stack.pop()
                    pts.append((x, y))
                    for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                        nx, ny = x + dx, y + dy
                        if 0 <= nx < w and 0 <= ny < h and not seen[ny][nx] \
                                and self._near(px[nx, ny], self.ACCENT):
                            seen[ny][nx] = True
                            stack.append((nx, ny))
                if len(pts) < min_area:
                    continue
                xs = [p[0] for p in pts]
                ys = [p[1] for p in pts]
                a = len(pts)
                if a > best[0]:
                    best = (a, int(sum(xs) / len(xs)) + box[0],
                            int(sum(ys) / len(ys)) + box[1])
        if best[0] < min_area:
            raise AssertionError(
                f"未能于 {box} 内定位到卡片主开关（最大 accent 色块面积 {best[0]} < {min_area}）")
        return (best[1], best[2])

    def _thumb_row_y(self, px, cols, box):
        best_y, best_n = 0, -1
        w = max(cols) + 1 if cols else 0
        for y in range(box[3] - box[1]):
            n = sum(1 for x in range(w) if x in cols and self._near(px[x, y], self.ACCENT))
            if n > best_n:
                best_n, best_y = n, y
        return best_y + box[1]
