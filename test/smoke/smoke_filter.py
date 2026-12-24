"""smoke_filter.py — 独立滤波器验收（RBJ HP/LP/BP）。

验收标准：
  1. 关闭时直通；type 越界钳位 0..2。
  2. HP@80Hz：30Hz 衰减 >10dB，1kHz 通过（±3%）。
  3. LP@200Hz：2kHz 衰减 >10dB，50Hz 通过（±3%）。
  4. BP@1kHz Q=1：1kHz 通过（-3dB 内），100Hz/10kHz 衰减明显。
  5. set/get 回读对称。
  6. 多采样率（F-08/F-15）：44.1k / 96k / 32k 的 HP/LP 响应；32k 下
     20kHz 请求按 0.49·fs 钳制（10kHz 通过、15.5kHz 衰减）。
  7. 掩码契约（F-05/F-15）：离散 MC 按 filter.channels 逐声道（0x01 只处理 FL）；
     立体声/矩阵路径忽略掩码（既有口径，UI 有提示）。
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
DLL = os.environ.get("AURADSP_DLL") or EA.require_engine_lib()
if not os.path.exists(DLL):
    print(f"Error: DLL not found at {DLL}")
    sys.exit(1)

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


def set_i(pid, v):
    return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)


def set_f(pid, v):
    return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f32(v)), 4)


def get_f(pid):
    v = f32(0)
    rc = dll.auradsp_get_param(h, pid.encode(), ctypes.byref(v), 4)
    if rc != 0:
        raise AssertionError(f"get_param {pid!r} rc={rc}")  # TST1-28
    return rc, v.value


def get_i(pid):
    v = i32(0)
    rc = dll.auradsp_get_param(h, pid.encode(), ctypes.byref(v), 4)
    if rc != 0:
        raise AssertionError(f"get_param {pid!r} rc={rc}")  # TST1-28
    return rc, v.value


def run_sine(freq, amp=0.3, blocks=24):
    n0 = 0
    rms = 0.0
    for b in range(blocks):
        buf = (ctypes.c_float * (BLOCK * 2))()
        for i in range(BLOCK):
            s = amp * math.sin(2 * math.pi * freq * (n0 + i) / SR)
            buf[i * 2] = s
            buf[i * 2 + 1] = s
        out = (ctypes.c_float * (BLOCK * 2))()
        dll.auradsp_process(h, buf, out, BLOCK)
        n0 += BLOCK
        if b >= blocks - 4:
            acc = sum(out[i * 2] ** 2 for i in range(BLOCK)) / BLOCK
            rms += math.sqrt(acc)
    return rms / 4.0


expect = 0.3 / math.sqrt(2)

# 0. 回读 + 钳位
check('enable set/get', set_i('filter.enable', 1) == 0 and get_i('filter.enable') == (0, 1))
set_i('filter.type', 9)
check('type clamp 2', get_i('filter.type') == (0, 2))
check('freq set/get', set_f('filter.freq', 80.0) == 0 and abs(get_f('filter.freq')[1] - 80.0) < 1e-3)
check('q set/get', set_f('filter.q', 1.0) == 0 and abs(get_f('filter.q')[1] - 1.0) < 1e-6)

# 1. 关闭直通
set_i('filter.enable', 0)
r_off = run_sine(1000.0)
check('disabled passthrough', abs(r_off - expect) / expect < 0.02, 'rms=%.5f' % r_off)

# 2. HP@80：30Hz 衰减，1kHz 通过
set_i('filter.enable', 1)
set_i('filter.type', 0)
set_f('filter.freq', 80.0)
set_f('filter.q', 0.707)
r30 = run_sine(30.0)
r1k = run_sine(1000.0)
check('HP kills 30Hz (>-10dB)', r30 < expect * 0.32, 'rms=%.5f' % r30)
check('HP passes 1kHz (+-3%)', abs(r1k - expect) / expect < 0.03, 'rms=%.5f' % r1k)

# 3. LP@200：2kHz 衰减，50Hz 通过
set_i('filter.type', 1)
set_f('filter.freq', 200.0)
r2k = run_sine(2000.0)
r50 = run_sine(50.0)
check('LP kills 2kHz (>-10dB)', r2k < expect * 0.32, 'rms=%.5f' % r2k)
check('LP passes 50Hz (+-3%)', abs(r50 - expect) / expect < 0.03, 'rms=%.5f' % r50)

# 4. BP@1k Q=1：中心通过（-3dB 内），两翼衰减
set_i('filter.type', 2)
set_f('filter.freq', 1000.0)
set_f('filter.q', 1.0)
rc = run_sine(1000.0)
r100 = run_sine(100.0)
r10k = run_sine(10000.0)
check('BP passes center (>-3dB)', rc > expect * 0.707, 'rms=%.5f' % rc)
check('BP kills 100Hz', r100 < expect * 0.5, 'rms=%.5f' % r100)
check('BP kills 10kHz', r10k < expect * 0.5, 'rms=%.5f' % r10k)

dll.auradsp_destroy(h)


# 5. 多采样率（F-08/F-15）：44.1k / 96k / 32k
def run_rate(rate):
    hh = dll.auradsp_create(rate, BLOCK)
    assert hh, 'create failed at %s' % rate

    def si(pid, v):
        return dll.auradsp_set_param(hh, pid.encode(), ctypes.byref(i32(v)), 4)

    def sf(pid, v):
        return dll.auradsp_set_param(hh, pid.encode(), ctypes.byref(f32(v)), 4)

    def sine(freq, amp=0.3, blocks=24):
        n0 = 0
        rms = 0.0
        for b in range(blocks):
            buf = (ctypes.c_float * (BLOCK * 2))()
            for i in range(BLOCK):
                s = amp * math.sin(2 * math.pi * freq * (n0 + i) / rate)
                buf[i * 2] = s
                buf[i * 2 + 1] = s
            out = (ctypes.c_float * (BLOCK * 2))()
            dll.auradsp_process(hh, buf, out, BLOCK)
            n0 += BLOCK
            if b >= blocks - 4:
                acc = sum(out[i * 2] ** 2 for i in range(BLOCK)) / BLOCK
                rms += math.sqrt(acc)
        return rms / 4.0

    tag = '%dk' % (rate // 1000)
    si('filter.enable', 1)
    si('filter.type', 0)
    sf('filter.freq', 80.0)
    sf('filter.q', 0.707)
    r30 = sine(30.0)
    r1k = sine(1000.0)
    check('HP@80 %s: 30Hz killed (>-10dB)' % tag, r30 < expect * 0.32, 'rms=%.5f' % r30)
    check('HP@80 %s: 1kHz passes (+-3%%)' % tag, abs(r1k - expect) / expect < 0.03, 'rms=%.5f' % r1k)
    si('filter.type', 1)
    sf('filter.freq', 200.0)
    r2k = sine(2000.0)
    r50 = sine(50.0)
    check('LP@200 %s: 2kHz killed (>-10dB)' % tag, r2k < expect * 0.32, 'rms=%.5f' % r2k)
    check('LP@200 %s: 50Hz passes (+-3%%)' % tag, abs(r50 - expect) / expect < 0.03, 'rms=%.5f' % r50)
    if rate == 32000.0:
        si('filter.type', 1)
        sf('filter.freq', 20000.0)
        r10k = sine(10000.0)
        r155 = sine(15500.0)
        check('32k: 20kHz request clamped to 0.49fs (LP 10kHz passes)',
              abs(r10k - expect) / expect < 0.05, 'rms=%.5f' % r10k)
        check('32k: 20kHz request clamped to 0.49fs (LP 15.5kHz attenuated)',
              r155 < expect * 0.85, 'rms=%.5f' % r155)
    dll.auradsp_destroy(hh)


for _rate in (44100.0, 96000.0, 32000.0):
    run_rate(_rate)


# 6. 掩码契约（F-05/F-15）
def run_mc_filter(mask):
    hh = dll.auradsp_create(SR, BLOCK)
    assert hh, 'create failed'

    def si(pid, v):
        return dll.auradsp_set_param(hh, pid.encode(), ctypes.byref(i32(v)), 4)

    def sf(pid, v):
        return dll.auradsp_set_param(hh, pid.encode(), ctypes.byref(f32(v)), 4)

    si('channels.count', 6)
    si('channels.mode', 1)
    si('filter.enable', 1)
    si('filter.type', 0)
    sf('filter.freq', 80.0)
    sf('filter.q', 0.707)
    si('filter.channels', mask)
    n0 = 0
    acc = [0.0] * 6
    for b in range(24):
        buf = (ctypes.c_float * (BLOCK * 6))()
        out = (ctypes.c_float * (BLOCK * 6))()
        for i in range(BLOCK):
            # FL=30Hz（HP@80 衰减），FR=1kHz（测量窗 2048 样本≈42.67 周期，RMS 稳定）
            buf[i * 6 + 0] = 0.3 * math.sin(2 * math.pi * 30.0 * (n0 + i) / SR)
            buf[i * 6 + 1] = 0.3 * math.sin(2 * math.pi * 1000.0 * (n0 + i) / SR)
            for c in range(2, 6):
                buf[i * 6 + c] = 0.0
        dll.auradsp_process(hh, buf, out, BLOCK)
        n0 += BLOCK
        if b >= 20:
            for c in range(6):
                acc[c] += math.sqrt(
                    sum(out[i * 6 + c] ** 2 for i in range(BLOCK)) / BLOCK)
    dll.auradsp_destroy(hh)
    return [a / 4.0 for a in acc]


mc_fl = run_mc_filter(0x01)
check('MC filter mask 0x01: FL killed, FR passes',
      mc_fl[0] < expect * 0.32 and abs(mc_fl[1] - expect) / expect < 0.03,
      'FL=%.5f FR=%.5f' % (mc_fl[0], mc_fl[1]))

# 立体声路径忽略掩码（F-05 既有口径，UI 有提示；此处钉住现状防无意变更）
hs = dll.auradsp_create(SR, BLOCK)
assert hs, 'create failed'


def s_set_i(pid, v):
    return dll.auradsp_set_param(hs, pid.encode(), ctypes.byref(i32(v)), 4)


def s_set_f(pid, v):
    return dll.auradsp_set_param(hs, pid.encode(), ctypes.byref(f32(v)), 4)


s_set_i('filter.enable', 1)
s_set_i('filter.type', 0)
s_set_f('filter.freq', 80.0)
s_set_f('filter.q', 0.707)
s_set_i('filter.channels', 0)
n0 = 0
rms = 0.0
for b in range(24):
    buf = (ctypes.c_float * (BLOCK * 2))()
    out = (ctypes.c_float * (BLOCK * 2))()
    for i in range(BLOCK):
        s = 0.3 * math.sin(2 * math.pi * 30.0 * (n0 + i) / SR)
        buf[i * 2] = s
        buf[i * 2 + 1] = s
    dll.auradsp_process(hs, buf, out, BLOCK)
    n0 += BLOCK
    if b >= 20:
        rms += math.sqrt(sum(out[i * 2] ** 2 for i in range(BLOCK)) / BLOCK)
rms /= 4.0
check('stereo path ignores filter.channels mask (documented F-05 contract)',
      rms < expect * 0.32, 'rms=%.5f' % rms)
dll.auradsp_destroy(hs)

print()
if FAIL:
    print('FILTER FAILURES:', FAIL)
    sys.exit(1)
print('filter: all checks passed')
