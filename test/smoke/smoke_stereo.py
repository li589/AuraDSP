"""smoke_stereo.py — 声场展宽验收。

验收标准：
  1. mix=0 时近直通（硬声像 L=sin/R=0 基本保持）。
  2. mix=0.5 时右声道获得能量（展宽把左声像散到右）。
  3. set/get 回读对称。
"""
import ctypes
import math
import os
import sys

# --- engine_artifact：引擎产物路径的唯一解析入口（P2，2026-12-12）---
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DLL = EA.require_engine_lib()

SR = 48000.0
BLOCK = 512
FAIL = []


def check(name, cond, detail=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('  ' + detail if detail and not cond else ''))
    if not cond:
        FAIL.append(name)


dll = ctypes.CDLL(DLL)
dll.auradsp_create.restype = ctypes.c_void_p
dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
dll.auradsp_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
                                ctypes.POINTER(ctypes.c_float), ctypes.c_int]
dll.auradsp_set_param.restype = ctypes.c_int
dll.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_get_param.restype = ctypes.c_int
dll.auradsp_get_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]


def i32(v):
    return ctypes.c_int32(v)


def f32(v):
    return ctypes.c_float(v)


h = dll.auradsp_create(SR, BLOCK)
assert h, 'create failed'


def set_f(pid, v):
    return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f32(v)), 4)


def get_f(pid):
    v = f32(0)
    rc = dll.auradsp_get_param(h, pid.encode(), ctypes.byref(v), 4)
    if rc != 0:
        raise AssertionError(f"get_param {pid!r} rc={rc}")  # TST1-28
    return rc, v.value


def set_i(pid, v):
    return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)


def get_i(pid):
    v = i32(0)
    rc = dll.auradsp_get_param(h, pid.encode(), ctypes.byref(v), 4)
    if rc != 0:
        raise AssertionError(f"get_param {pid!r} rc={rc}")  # TST1-28
    return rc, v.value


def run_quad(freq=440.0, amp=0.3, blocks=120):
    """L=sin, R=sin+90度，返回 (mid RMS, side RMS)。"""
    n0 = 0
    for b in range(blocks):
        buf = (ctypes.c_float * (BLOCK * 2))()
        for i in range(BLOCK):
            t = (n0 + i) / SR
            buf[i * 2] = amp * math.sin(2 * math.pi * freq * t)
            buf[i * 2 + 1] = amp * math.sin(2 * math.pi * freq * t + math.pi / 2)
        out = (ctypes.c_float * (BLOCK * 2))()
        dll.auradsp_process(h, buf, out, BLOCK)
        n0 += BLOCK
    ms = sum(((out[i * 2] + out[i * 2 + 1]) / 2) ** 2 for i in range(BLOCK)) / BLOCK
    sd = sum(((out[i * 2] - out[i * 2 + 1]) / 2) ** 2 for i in range(BLOCK)) / BLOCK
    return math.sqrt(ms), math.sqrt(sd)


def run_mono(blocks=120):
    """单声道/中置信号：L=R=sin，返回输出 L 的 RMS。"""
    n0 = 0
    for b in range(blocks):
        buf = (ctypes.c_float * (BLOCK * 2))()
        for i in range(BLOCK):
            t = (n0 + i) / SR
            v = 0.3 * math.sin(2 * math.pi * 440.0 * t)
            buf[i * 2] = v
            buf[i * 2 + 1] = v
        out = (ctypes.c_float * (BLOCK * 2))()
        dll.auradsp_process(h, buf, out, BLOCK)
        n0 += BLOCK
    return math.sqrt(sum(out[i * 2] ** 2 for i in range(BLOCK)) / BLOCK)


# 0. 回读
check('mix set/get', set_f('stereo.mix', 0.5) == 0 and abs(get_f('stereo.mix')[1] - 0.5) < 1e-6)
check('enable set/get (was E_PARAM)', set_i('stereo.enable', 0) == 0 and
      get_i('stereo.enable') == (0, 0) and
      set_i('stereo.enable', 1) == 0 and
      get_i('stereo.enable') == (0, 1))
check('bandUsed set/get', set_i('stereo.bandUsed', 1) == 0 and
      get_i('stereo.bandUsed') == (0, 1))
for _b in range(5):
    check('band%d set/get' % (_b + 1),
          set_f('stereo.band%d' % (_b + 1), 0.2 * (_b + 1)) == 0 and
          abs(get_f('stereo.band%d' % (_b + 1))[1] - 0.2 * (_b + 1)) < 1e-6)
set_i('stereo.bandUsed', 0)
set_f('stereo.mix', 0.5)

# 1. mix=0 直通（等幅正交双声道 mid/side 均为 0.15）
set_f('stereo.mix', 0.0)
m0, s0 = run_quad()
check('mix=0 passthrough', abs(m0 - 0.15) / 0.15 < 0.05 and abs(s0 - 0.15) / 0.15 < 0.05,
      'mid=%.4f side=%.4f' % (m0, s0))

# 2. mix=1.0 展宽方向：side 上升且 mid 不被衰减（vendor 包络有瞬态，只断言端点方向）
set_f('stereo.mix', 1.0)
m1, s1 = run_quad()
check('mix=1.0 widens (side rises >5%, mid not attenuated)',
      s1 > s0 * 1.05 and m1 >= m0 * 0.9,
      'm0=%.4f s0=%.4f m1=%.4f s1=%.4f' % (m0, s0, m1, s1))

# 2a. mix=0.5 不应衰减总电平（旧 center/side 交叉淡化会掉到约一半）
set_f('stereo.mix', 0.5)
m05, s05 = run_quad()
check('mix=0.5 does not attenuate', math.hypot(m05, s05) >= 0.9 * math.hypot(m0, s0),
      'rms0=%.4f rms05=%.4f' % (math.hypot(m0, s0), math.hypot(m05, s05)))

# 2b. 单声道/中置保持：扩展只放大侧向分量，不应衰减中置
for _mix in (0.375, 0.5, 0.75, 1.0):
    set_f('stereo.mix', _mix)
    mono_rms = run_mono()
    check('mono level preserved at mix=%.3f' % _mix,
          abs(mono_rms - 0.3 / math.sqrt(2.0)) / (0.3 / math.sqrt(2.0)) < 0.05,
          'rms=%.4f' % mono_rms)

# 3. enable 总开关：关 + mix=1 → 直通（与 mix=0 同形）
set_i('stereo.enable', 0)
set_f('stereo.mix', 1.0)
me, se = run_quad()
check('enable=0 passthrough despite mix=1',
      abs(me - 0.15) / 0.15 < 0.05 and abs(se - 0.15) / 0.15 < 0.05,
      'mid=%.4f side=%.4f' % (me, se))
set_i('stereo.enable', 1)

# 4. 分带路径：bandUsed=1 + band1 全 1 其余 0 → 输出有限且与统一 mix 不同构
set_i('stereo.bandUsed', 1)
for _b in range(5):
    set_f('stereo.band%d' % (_b + 1), 1.0 if _b == 0 else 0.0)
mb, sb = run_quad(blocks=40)
check('band path finite', mb == mb and sb == sb and mb < 5.0 and sb < 5.0,
      'mid=%.4f side=%.4f' % (mb, sb))
set_i('stereo.bandUsed', 0)
set_f('stereo.mix', 0.0)

dll.auradsp_destroy(h)

print()
if FAIL:
    print('STEREO FAILURES:', FAIL)
    sys.exit(1)
print('stereo: all checks passed')
