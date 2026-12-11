# -*- coding: utf-8 -*-
"""引擎几何钉死回归（2026-12-05 五域审查 T3 的引擎侧依据）。

libauradsp_effect.so 的数据面按 open() 的声道数备缓冲，所以引擎的处理宽度
必须恒等于它：AuradspEngine 在 open()/reset() 用 auradsp_request_geometry 记下
{代号, 声道, 模式}（mPinned），process() 只走带期望几何的
auradsp_process_geometry。本门禁用引擎产物活体钉住这条链路依赖的引擎语义：

  G1（危险对照）无期望几何的 auradsp_process 会激活任何 pending：外来
     channels.count=6 把处理宽度改到立体声缓冲之外（守卫区被改写）。修复前的
     HAL 走的正是这个入口（审查 G3-3）。
  G2 带期望几何的处理在「active == expected、另有 pending」时保留 active；
     期望的 mode 不符同样返回 E_STATE 且不碰样本。
  G3 非默认宽度（4 声道）的钉死在首块激活，之后同样不被外来 pending 改宽。
  G4 过期的钉死值（引擎重建后未重钉）返回 AURADSP_E_STATE 且不碰样本；
     代号 0 返回 E_PARAM；重新钉死后恢复处理。
  R   反向自检：把带期望几何的入口换成「忽略 expected、走无期望几何入口并
     谎报 OK」的替身（即修复前 HAL 的调用形态），G2/G3/G4 必须全部变红。

被处理过的样本必然改变（post.gain=+6dB），没被处理的保持原值——以此区分
「处理了」与「没碰」。每个用例在独立子进程里加载引擎（崩溃不吞后续用例）。

用法：python test/smoke/smoke_geometry_pin.py（退出码 0 = 全绿；产物缺失时 SKIP）
"""
import ctypes
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "test"))
from engine_artifact import find_engine_lib  # noqa: E402

try:
    DLL = os.environ.get("AURADSP_ENGINE_DLL") or find_engine_lib()
except ValueError:  # 无引擎产物定义的平台
    DLL = None

SR, N = 48000.0, 256
MAX_BLOCK = 1024
AURADSP_OK = 0
AURADSP_E_PARAM = -1
AURADSP_E_STATE = -4
INPUT = 0.25
SENTINEL = 7.0
EPS = 1e-6
CASE_SECONDS = 30
STALE_GENERATION = 1 << 40

FAILURES = []


class Geometry(ctypes.Structure):
    _fields_ = [("generation", ctypes.c_uint64),
                ("channels", ctypes.c_int32),
                ("mode", ctypes.c_int32)]


class Api:
    """ctypes 绑定；子类替换单个入口做反向自检。"""

    def __init__(self, dll):
        dll.auradsp_create.restype = ctypes.c_void_p
        dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
        dll.auradsp_destroy.argtypes = [ctypes.c_void_p]
        dll.auradsp_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
                                        ctypes.POINTER(ctypes.c_float), ctypes.c_int]
        dll.auradsp_process_geometry.restype = ctypes.c_int
        dll.auradsp_process_geometry.argtypes = [
            ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
            ctypes.POINTER(ctypes.c_float), ctypes.c_int, ctypes.POINTER(Geometry)]
        dll.auradsp_request_geometry.restype = ctypes.c_int
        dll.auradsp_request_geometry.argtypes = [
            ctypes.c_void_p, ctypes.c_int32, ctypes.c_int32, ctypes.POINTER(ctypes.c_uint64)]
        dll.auradsp_get_active_geometry.restype = ctypes.c_int
        dll.auradsp_get_active_geometry.argtypes = [ctypes.c_void_p,
                                                    ctypes.POINTER(Geometry)]
        dll.auradsp_set_param.restype = ctypes.c_int
        dll.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                          ctypes.c_void_p, ctypes.c_uint32]
        self.dll = dll

    def create(self):
        return self.dll.auradsp_create(SR, MAX_BLOCK)

    def destroy(self, handle):
        self.dll.auradsp_destroy(handle)

    def set_float(self, handle, param_id, value):
        data = ctypes.c_float(value)
        return self.dll.auradsp_set_param(handle, param_id.encode(), ctypes.byref(data), 4)

    def set_int(self, handle, param_id, value):
        data = ctypes.c_int32(value)
        return self.dll.auradsp_set_param(handle, param_id.encode(), ctypes.byref(data), 4)

    def request(self, handle, channels, mode=0):
        generation = ctypes.c_uint64(0)
        rc = self.dll.auradsp_request_geometry(handle, channels, mode,
                                               ctypes.byref(generation))
        return rc, generation.value

    def active(self, handle):
        geometry = Geometry()
        rc = self.dll.auradsp_get_active_geometry(handle, ctypes.byref(geometry))
        return rc, (geometry.generation, geometry.channels, geometry.mode)

    def process_plain(self, handle, buf):
        self.dll.auradsp_process(handle, buf, buf, N)

    def process_pinned(self, handle, buf, expected):
        return self.dll.auradsp_process_geometry(handle, buf, buf, N,
                                                 ctypes.byref(expected))


class IgnoresExpectedApi(Api):
    """修复前 HAL 的调用形态：忽略 expected，走无期望几何的入口并谎报 OK。"""

    def process_pinned(self, handle, buf, expected):
        self.process_plain(handle, buf)
        return AURADSP_OK


def expect(name, ok, detail=""):
    if ok:
        print("PASS  %s" % name)
        return
    FAILURES.append(name)
    print("FAIL  %s%s" % (name, (": " + detail) if detail else ""))


def make_buffer(live, total):
    """前 live 个采样是输入，其余是守卫区哨兵。"""
    buf = (ctypes.c_float * total)()
    for i in range(total):
        buf[i] = INPUT if i < live else SENTINEL
    return buf


def guard_touched(buf, start):
    return any(abs(buf[i] - SENTINEL) > EPS for i in range(start, len(buf)))


def changed(buf, index):
    return abs(buf[index] - INPUT) > EPS


def snapshot(buf):
    return [buf[i] for i in range(len(buf))]


def opened(api):
    handle = api.create()
    if not handle:
        raise RuntimeError("auradsp_create failed")
    if api.set_float(handle, "post.gain", 6.0) != AURADSP_OK:
        raise RuntimeError("post.gain rejected")
    return handle


def case_plain_follows_foreign(api):
    """G1：无期望几何的入口激活任何 pending（危险对照）。"""
    handle = opened(api)
    try:
        buf = make_buffer(N * 2, N * 8)
        api.process_plain(handle, buf)
        expect("G1 默认 2 声道：无期望几何的处理不触碰立体声之外",
               not guard_touched(buf, N * 2))
        expect("G1 默认 2 声道：块确实被处理（+6dB）", changed(buf, 0),
               "buf[0]=%r" % buf[0])
        rc = api.set_int(handle, "channels.count", 6)
        expect("G1 外来 channels.count=6 被引擎接受", rc == AURADSP_OK, "rc=%d" % rc)
        api.process_plain(handle, buf)
        qrc, active = api.active(handle)
        expect("G1 外来 channels.count 后无期望几何的处理被改宽",
               qrc == AURADSP_OK and active[1] == 6, "active=%r" % (active,))
        expect("G1 改宽后立体声之外的守卫区被改写", guard_touched(buf, N * 2))
    finally:
        api.destroy(handle)


def case_pinned_stereo_holds(api):
    """G2：active == expected 且另有 pending 时保留 active；mode 不符即 E_STATE。"""
    handle = opened(api)
    try:
        rc, generation = api.request(handle, 2)
        expect("G2 请求 2 声道几何成功且代号非零",
               rc == AURADSP_OK and generation != 0, "rc=%d gen=%d" % (rc, generation))
        pinned = Geometry(generation, 2, 0)
        buf = make_buffer(N * 2, N * 8)
        rc = api.process_pinned(handle, buf, pinned)
        expect("G2 首块按钉死几何处理", rc == AURADSP_OK and changed(buf, 0),
               "rc=%d buf[0]=%r" % (rc, buf[0]))
        expect("G2 钉死 2 声道不触碰立体声之外", not guard_touched(buf, N * 2))
        rc = api.set_int(handle, "channels.count", 6)
        expect("G2 外来 channels.count=6 被引擎接受", rc == AURADSP_OK, "rc=%d" % rc)
        rc = api.process_pinned(handle, buf, pinned)
        qrc, active = api.active(handle)
        expect("G2 外来 pending 不被激活",
               rc == AURADSP_OK and qrc == AURADSP_OK and active == (generation, 2, 0),
               "rc=%d active=%r" % (rc, active))
        expect("G2 外来 pending 下守卫区保持原样", not guard_touched(buf, N * 2))
        before = snapshot(buf)
        rc = api.process_pinned(handle, buf, Geometry(generation, 2, 1))
        qrc, active = api.active(handle)
        expect("G2 期望的 mode 不符返回 E_STATE 且不碰样本",
               rc == AURADSP_E_STATE and snapshot(buf) == before
               and qrc == AURADSP_OK and active == (generation, 2, 0),
               "rc=%d active=%r" % (rc, active))
    finally:
        api.destroy(handle)


def case_pinned_quad_holds(api):
    """G3：非默认宽度在首块激活，之后不被外来 pending 改宽。"""
    handle = opened(api)
    try:
        rc, generation = api.request(handle, 4)
        expect("G3 请求 4 声道几何成功且代号非零",
               rc == AURADSP_OK and generation != 0, "rc=%d gen=%d" % (rc, generation))
        pinned = Geometry(generation, 4, 0)
        buf = make_buffer(N * 4, N * 8)
        rc = api.process_pinned(handle, buf, pinned)
        qrc, active = api.active(handle)
        live_changed = any(changed(buf, i) for i in range(N * 4))
        expect("G3 首块激活 4 声道钉死几何",
               rc == AURADSP_OK and qrc == AURADSP_OK
               and active == (generation, 4, 0) and live_changed,
               "rc=%d active=%r live_changed=%r" % (rc, active, live_changed))
        expect("G3 钉死 4 声道不触碰 4 声道之外", not guard_touched(buf, N * 4))
        rc = api.set_int(handle, "channels.count", 2)
        expect("G3 外来 channels.count=2 被引擎接受", rc == AURADSP_OK, "rc=%d" % rc)
        rc = api.process_pinned(handle, buf, pinned)
        qrc, active = api.active(handle)
        expect("G3 外来 pending 不被激活",
               rc == AURADSP_OK and qrc == AURADSP_OK and active == (generation, 4, 0),
               "rc=%d active=%r" % (rc, active))
        expect("G3 外来 pending 下守卫区保持原样", not guard_touched(buf, N * 4))
    finally:
        api.destroy(handle)


def case_stale_pin(api):
    """G4：过期钉死 → E_STATE 且不碰样本；代号 0 → E_PARAM；重钉后恢复。"""
    handle = opened(api)
    try:
        buf = make_buffer(N * 2, N * 8)
        initial = snapshot(buf)
        rc = api.process_pinned(handle, buf, Geometry(0, 2, 0))
        expect("G4 期望几何代号 0 返回 E_PARAM",
               rc == AURADSP_E_PARAM and snapshot(buf) == initial, "rc=%d" % rc)
        rc_before, before = api.active(handle)
        rc = api.process_pinned(handle, buf, Geometry(STALE_GENERATION, 2, 0))
        qrc, after = api.active(handle)
        expect("G4 过期钉死返回 E_STATE 且不碰样本",
               rc == AURADSP_E_STATE and snapshot(buf) == initial, "rc=%d" % rc)
        expect("G4 过期钉死不改变 active",
               rc_before == AURADSP_OK and qrc == AURADSP_OK and after == before,
               "before=%r after=%r" % (before, after))
        rc, generation = api.request(handle, 2)
        expect("G4 重新请求 2 声道几何成功且代号非零",
               rc == AURADSP_OK and generation != 0, "rc=%d gen=%d" % (rc, generation))
        rc = api.process_pinned(handle, buf, Geometry(generation, 2, 0))
        expect("G4 重新钉死后恢复处理", rc == AURADSP_OK and changed(buf, 0),
               "rc=%d buf[0]=%r" % (rc, buf[0]))
    finally:
        api.destroy(handle)


CASES = [
    ("G1 无期望几何入口激活外来 pending（危险对照）", case_plain_follows_foreign),
    ("G2 钉死 2 声道不被外来 pending 改宽", case_pinned_stereo_holds),
    ("G3 钉死 4 声道首块激活且不被改宽", case_pinned_quad_holds),
    ("G4 过期钉死 E_STATE、重钉恢复", case_stale_pin),
]
# 反向自检覆盖的用例：替身必须让它们变红，否则门禁没有鉴别力。
REVERSE_CASES = [1, 2, 3]


def run_case(index, reverse):
    api = (IgnoresExpectedApi if reverse else Api)(ctypes.CDLL(DLL))
    name = CASES[index][0]
    try:
        CASES[index][1](api)
    except Exception as exc:  # 子进程：任何异常都算该用例失败
        FAILURES.append(name)
        # TST1-17: 异常用与断言失败不同的标记，反向自检不得把
        # 崩溃/异常计为「按断言变红」。
        print("EXCEPTION  %s raised %r" % (name, exc))
    return 1 if FAILURES else 0


def launch(index, reverse):
    args = [sys.executable, os.path.abspath(__file__), "--run-case", str(index)]
    if reverse:
        args.append("--reverse")
    env = dict(os.environ)
    env["PYTHONIOENCODING"] = "utf-8"
    try:
        # 子进程按 PYTHONIOENCODING=utf-8 输出（含中文 PASS 行），父进程必须
        # 显式按 UTF-8 解码：不指定 encoding 时跟随系统 ANSI 码页（中文 Windows
        # 为 GBK），会在 communicate 的读线程里抛 UnicodeDecodeError，输出被丢、
        # 用例退化成超时 → 本门禁在中文 Windows 上必红（2026-12-11 实测）。
        result = subprocess.run(args, cwd=ROOT, env=env, capture_output=True,
                                text=True, encoding="utf-8", errors="replace",
                                timeout=CASE_SECONDS, check=False)
    except subprocess.TimeoutExpired:
        return None, "timeout after %ds" % CASE_SECONDS, False
    output = (result.stdout or "") + (result.stderr or "")
    lowered = output.lower()
    sanitizer = any(token in lowered for token in (
        "addresssanitizer", "undefinedbehaviorsanitizer", "asan:", "ubsan:",
        "runtime error:"))
    bounded = output if len(output) <= 4000 else output[:4000] + "\n[truncated]"
    return result.returncode, bounded, sanitizer


def main():
    if len(sys.argv) >= 3 and sys.argv[1] == "--run-case":
        return run_case(int(sys.argv[2]), "--reverse" in sys.argv[3:])
    if not DLL or not os.path.isfile(DLL):
        print("SKIP（引擎产物不存在：%s）" % DLL)
        return 0

    failures = []
    print("引擎产物：%s" % DLL)
    for index, (name, _) in enumerate(CASES):
        rc, output, sanitizer = launch(index, reverse=False)
        if rc == 0 and not sanitizer:
            print("PASS  %s" % name)
        else:
            failures.append(name)
            print("FAIL  %s: rc=%s sanitizer=%s" % (name, rc, sanitizer))
            if output and output.strip():
                print(output.rstrip())

    for index in REVERSE_CASES:
        name = "反向自检 " + CASES[index][0]
        rc, output, sanitizer = launch(index, reverse=True)
        # 必须是断言变红：崩溃/超时/消毒器报告不算有鉴别力。
        # TST1-17: 要求本用例的 FAIL 标记，且无异常/堆栈标记。
        red_by_assertion = (
            rc not in (None, 0)
            and ("FAIL  G%d" % (index + 1)) in output
            and "EXCEPTION" not in output
            and "raised" not in output
            and "Traceback" not in output)
        if red_by_assertion and not sanitizer:
            print("PASS  %s（替身下变红）" % name)
        else:
            failures.append(name)
            print("FAIL  %s：未按断言变红 rc=%s sanitizer=%s" % (name, rc, sanitizer))
            if output and output.strip():
                print(output.rstrip())

    print("=" * 46)
    if failures:
        print("FAILURES: %s" % failures)
        return 1
    print("ALL PASS：带期望几何的块入口不被外来 pending 改宽")
    return 0


if __name__ == "__main__":
    sys.exit(main())
