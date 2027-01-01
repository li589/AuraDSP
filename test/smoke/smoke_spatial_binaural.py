# -*- coding: utf-8 -*-
"""smoke_spatial_binaural.py — B1 多声道→双耳虚拟环绕验收。

验收：
  1. 5.1 环绕声道只进 FL/FR；左环绕偏左、右环绕偏右。
  2. 中置双耳对称；LFE 低通后双耳轻混。
  3. 7.1 后环绕方位可辨；8ch 输出其余声道全零。
  4. 头旋转改变声像；mix=0 回到干声下混。
  5. binaural=0 时保持旧多声道直通路径（不回归）。
"""
import ctypes
import math
import os
import sys
import time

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
    print(('PASS  ' if cond else 'FAIL  ') + name +
          ('  ' + detail if detail and not cond else ''))
    if not cond:
        FAIL.append(name)


dll = ctypes.CDLL(DLL)
dll.auradsp_create.restype = ctypes.c_void_p
dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
dll.auradsp_process.argtypes = [ctypes.c_void_p,
                                ctypes.POINTER(ctypes.c_float),
                                ctypes.POINTER(ctypes.c_float), ctypes.c_int]
dll.auradsp_set_param.restype = ctypes.c_int
dll.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_get_param.restype = ctypes.c_int
dll.auradsp_get_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_hrtf_load.argtypes = [ctypes.c_void_p,
                                  ctypes.POINTER(ctypes.c_float),
                                  ctypes.POINTER(ctypes.c_float),
                                  ctypes.POINTER(ctypes.c_float),
                                  ctypes.c_int, ctypes.c_int, ctypes.c_int]
dll.auradsp_hrtf_clear.argtypes = [ctypes.c_void_p]
dll.auradsp_hrtf_info.argtypes = [ctypes.c_void_p,
                                  ctypes.POINTER(ctypes.c_int),
                                  ctypes.POINTER(ctypes.c_int),
                                  ctypes.POINTER(ctypes.c_int)]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]


class Geometry(ctypes.Structure):
    _fields_ = [("generation", ctypes.c_uint64),
                ("channels", ctypes.c_int32),
                ("mode", ctypes.c_int32)]


dll.auradsp_process_geometry.restype = ctypes.c_int
dll.auradsp_process_geometry.argtypes = [
    ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
    ctypes.POINTER(ctypes.c_float), ctypes.c_int, ctypes.POINTER(Geometry)]
dll.auradsp_request_geometry.restype = ctypes.c_int
dll.auradsp_request_geometry.argtypes = [
    ctypes.c_void_p, ctypes.c_int32, ctypes.c_int32,
    ctypes.POINTER(ctypes.c_uint64)]
dll.auradsp_get_active_geometry.restype = ctypes.c_int
dll.auradsp_get_active_geometry.argtypes = [ctypes.c_void_p,
                                            ctypes.POINTER(Geometry)]


def load_hrir(h, dirs, left, right, taps, rate=48000):
    d = (ctypes.c_float * (len(dirs) * 2))(*dirs)
    l = (ctypes.c_float * (len(left)))()
    r = (ctypes.c_float * (len(right)))()
    for i in range(len(left)):
        l[i] = left[i]
        r[i] = right[i]
    return dll.auradsp_hrtf_load(
        h, d, l, r, len(dirs) // 2, int(taps), int(rate))


def i32(v):
    return ctypes.c_int32(v)


def f32(v):
    return ctypes.c_float(v)


def make(ch, binaural=1, head=0.0, mix=1.0, mode=0, autogain=0, room=0.0,
         output=0, pitch=0.0, roll=0.0, dist=0.0, motion=1, speed=30.0):
    h = dll.auradsp_create(SR, BLOCK)
    assert h, 'create failed'
    dll.auradsp_set_param(h, b'channels.count', ctypes.byref(i32(ch)), 4)
    dll.auradsp_set_param(h, b'channels.mode', ctypes.byref(i32(mode)), 4)
    dll.auradsp_set_param(h, b'spatial.enable', ctypes.byref(i32(1)), 4)
    dll.auradsp_set_param(h, b'spatial.binaural', ctypes.byref(i32(binaural)), 4)
    dll.auradsp_set_param(h, b'spatial.room', ctypes.byref(f32(room)), 4)
    dll.auradsp_set_param(h, b'spatial.mix', ctypes.byref(f32(mix)), 4)
    dll.auradsp_set_param(h, b'spatial.headazim', ctypes.byref(f32(head)), 4)
    dll.auradsp_set_param(h, b'spatial.autogain', ctypes.byref(i32(autogain)), 4)
    dll.auradsp_set_param(h, b'spatial.output', ctypes.byref(i32(output)), 4)
    dll.auradsp_set_param(h, b'spatial.headpitch', ctypes.byref(f32(pitch)), 4)
    dll.auradsp_set_param(h, b'spatial.headroll', ctypes.byref(f32(roll)), 4)
    dll.auradsp_set_param(h, b'spatial.distance', ctypes.byref(f32(dist)), 4)
    dll.auradsp_set_param(h, b'spatial.motion', ctypes.byref(i32(motion)), 4)
    dll.auradsp_set_param(h, b'spatial.motion_speed',
                          ctypes.byref(f32(speed)), 4)
    return h


def run_channel(ch, idx, freq=440.0, blocks=18, **kw):
    h = make(ch, **kw)
    n0 = 0
    acc = [0.0] * ch
    for b in range(blocks):
        buf = (ctypes.c_float * (BLOCK * ch))()
        for i in range(BLOCK):
            s = 0.25 * math.sin(2 * math.pi * freq * (n0 + i) / SR)
            buf[i * ch + idx] = s
        out = (ctypes.c_float * (BLOCK * ch))()
        dll.auradsp_process(h, buf, out, BLOCK)
        if b >= blocks - 4:
            for i in range(BLOCK):
                for c in range(ch):
                    acc[c] += out[i * ch + c] ** 2
        n0 += BLOCK
    dll.auradsp_destroy(h)
    n = BLOCK * 4
    return [math.sqrt(v / n) for v in acc]


# 1. 5.1 左/右环绕方位
sl = run_channel(6, 4)
sr = run_channel(6, 5)
check('5.1 SL renders to both ears', sl[0] > 0.01 and sl[1] > 0.005)
check('5.1 SL steers left', sl[0] > sl[1] * 1.05, 'L=%.4f R=%.4f' % (sl[0], sl[1]))
check('5.1 SR steers right', sr[1] > sr[0] * 1.05, 'L=%.4f R=%.4f' % (sr[0], sr[1]))
check('5.1 binaural zeros C/LFE/SL/SR',
      all(v < 1e-5 for v in sl[2:]))

# 2. 中置对称 + LFE 双耳
c = run_channel(6, 2)
check('5.1 C symmetric', abs(c[0] - c[1]) / max(c[0], c[1], 1e-9) < 0.02,
      'L=%.4f R=%.4f' % (c[0], c[1]))
lfe = run_channel(6, 3, freq=60.0)
lfe_hi = run_channel(6, 3, freq=2000.0)
check('LFE reaches both ears', lfe[0] > 0.01 and lfe[1] > 0.01)
check('LFE is low-passed', lfe[0] > lfe_hi[0] * 3.0,
      '60Hz=%.4f 2k=%.4f' % (lfe[0], lfe_hi[0]))

# 3. 7.1 后环绕 + 输出静音边界
bl = run_channel(8, 6)
br = run_channel(8, 7)
check('7.1 BL steers left', bl[0] > bl[1] * 1.05, 'L=%.4f R=%.4f' % (bl[0], bl[1]))
check('7.1 BR steers right', br[1] > br[0] * 1.05, 'L=%.4f R=%.4f' % (br[0], br[1]))
check('8ch binaural zeros non-front',
      all(v < 1e-5 for v in bl[2:]))

# 4. 头旋转 + mix=0 干声
sl_rot = run_channel(6, 4, head=90.0)
check('headazim rotates binaural image',
      abs(sl_rot[0] - sl[0]) / max(sl[0], 1e-9) > 0.02,
      'base=%.4f rot=%.4f' % (sl[0], sl_rot[0]))
dry = run_channel(6, 4, mix=0.0)
check('mix=0 returns dry downmix (L only)',
      dry[0] > 0.01 and dry[1] < 1e-4,
      'L=%.4f R=%.4f' % (dry[0], dry[1]))

# 5. binaural=0 旧路径：离散模式下 SL 直通、FL/FR 不接收 SL
old = run_channel(6, 4, binaural=0, mode=1)
check('binaural=0 keeps old discrete path',
      old[4] > 0.01 and old[0] < 1e-4 and old[1] < 1e-4,
      'FL=%.4f FR=%.4f SL=%.4f' % (old[0], old[1], old[4]))

# 5b. BUG-S01：扬声器输出目标忽略 binaural 请求，保持物理多声道输出；
# 耳机目标仍走双耳（FL/FR 输出、其余不单独输出）。
spk = run_channel(6, 4, binaural=1, mode=1, output=2)
check('speaker target ignores binaural (SL passthrough)',
      spk[4] > 0.01 and spk[0] < 1e-4 and spk[1] < 1e-4,
      'FL=%.4f FR=%.4f SL=%.4f' % (spk[0], spk[1], spk[4]))
hp = run_channel(6, 4, binaural=1, mode=1, output=1)
check('headphone target keeps binaural', hp[0] > 0.01 and
      all(v < 1e-5 for v in hp[2:]))

# 5c. Phase 1：双耳路径也消费俯仰/侧倾/距离。
base_h = run_channel(6, 4, head=0.0)
base_hi = run_channel(6, 4, head=0.0, freq=4600.0)
pitch_h = run_channel(6, 4, head=0.0, pitch=45.0, freq=4600.0)
check('binaural headpitch steers height cue (>2%)',
      abs(pitch_h[0] - base_hi[0]) / max(pitch_h[0], base_hi[0], 1e-9) > 0.02,
      'pitch=%.4f base=%.4f' % (pitch_h[0], base_hi[0]))
roll_h = run_channel(6, 4, head=0.0, roll=40.0)
check('binaural headroll tilts gains',
      abs((roll_h[0] / max(roll_h[1], 1e-9)) -
          (base_h[0] / max(base_h[1], 1e-9))) > 0.02)
far_h = run_channel(6, 4, head=0.0, dist=0.8)
check('binaural distance attenuates', far_h[0] < base_h[0] * 0.95,
      'near=%.4f far=%.4f' % (base_h[0], far_h[0]))

# 5d. Phase 3 声像运动：0=固定（headazim 无效）、1=头部跟随、2=引擎自转。
_m0a = run_channel(6, 4, head=0.0, motion=0)
_m0b = run_channel(6, 4, head=90.0, motion=0)
check('motion=0 ignores headazim', _m0a == _m0b,
      'head0=%.5f head90=%.5f' % (_m0a[0], _m0b[0]))
_m1a = run_channel(6, 4, head=0.0, motion=1)
_m1b = run_channel(6, 4, head=90.0, motion=1)
check('motion=1 consumes headazim', abs(_m1a[0] - _m1b[0]) > 1e-3,
      'head0=%.5f head90=%.5f' % (_m1a[0], _m1b[0]))
def motion_ratio_range(speed, blocks=24):
    hh = make(6, binaural=1, motion=2, speed=speed, room=0.0, mix=1.0)
    ratios = []
    n0 = 0
    for b in range(blocks):
        buf = (ctypes.c_float * (BLOCK * 6))()
        for i in range(BLOCK):
            s = 0.25 * math.sin(2 * math.pi * 440.0 * (n0 + i) / SR)
            buf[i * 6 + 4] = s
        out = (ctypes.c_float * (BLOCK * 6))()
        dll.auradsp_process(hh, buf, out, BLOCK)
        n0 += BLOCK
        el = sum(out[i * 6] ** 2 for i in range(BLOCK))
        er = sum(out[i * 6 + 1] ** 2 for i in range(BLOCK))
        ratios.append(el / max(el + er, 1e-12))
    dll.auradsp_destroy(hh)
    return max(ratios) - min(ratios)


_static_range = motion_ratio_range(0.0)
_orbit_range = motion_ratio_range(180.0)
check('motion=2 speed=0 stays static', _static_range < 0.03,
      'range=%.4f' % _static_range)
check('motion=2 180deg/s orbits (image changes over time)',
      _orbit_range > _static_range * 2.0 and _orbit_range > 0.05,
      'static=%.4f orbit=%.4f' % (_static_range, _orbit_range))

# 6. 4ch / autogain 有限性
quad = run_channel(4, 2)
check('4ch quad back-left finite', quad[0] > 0.001 and quad[0] == quad[0])
ag = run_channel(6, 4, autogain=1)
check('binaural autogain finite/bounded',
      all(v == v and v < 10.0 for v in ag), str(ag))

# 7. B3c 镜像源反射在 binaural 总线同样生效：脉冲 IR 在 3ms 后的尾部
# 随 room 增长（稳态正弦会与延迟反射相干，不适合做能量断言）。
def binaural_tail(room, blocks=20, skip_ms=3.0):
    h = make(6, room=room)
    L, R = [], []
    for b in range(blocks):
        bi = (ctypes.c_float * (BLOCK * 6))()
        bo = (ctypes.c_float * (BLOCK * 6))()
        if b == 0:
            bi[4] = 1.0
        dll.auradsp_process(h, bi, bo, BLOCK)
        for i in range(BLOCK):
            L.append(bo[i * 6])
            R.append(bo[i * 6 + 1])
    dll.auradsp_destroy(h)
    a = int(skip_ms * SR / 1000.0)
    return sum(x * x for x in L[a:]) + sum(y * y for y in R[a:])


bt0 = binaural_tail(0.0)
bt7 = binaural_tail(0.7)
check('binaural B3c reflections add IR tail',
      bt7 > 1e-3 and bt7 > 5.0 * max(bt0, 1e-12),
      'tail0=%.3e tail07=%.3e' % (bt0, bt7))

lfe_dry = run_channel(6, 3, freq=60.0, mix=0.0)
check('mix=0 preserves low-passed LFE in both ears',
      lfe_dry[0] > 0.01 and lfe_dry[1] > 0.01,
      'L=%.4f R=%.4f' % (lfe_dry[0], lfe_dry[1]))

def spatial_runtime_and_high_rate_sweep():
    def configure(handle):
        dll.auradsp_set_param(handle, b'channels.count', ctypes.byref(i32(8)), 4)
        dll.auradsp_set_param(handle, b'channels.mode', ctypes.byref(i32(1)), 4)
        dll.auradsp_set_param(handle, b'spatial.enable', ctypes.byref(i32(1)), 4)
        dll.auradsp_set_param(handle, b'spatial.binaural', ctypes.byref(i32(1)), 4)
        dll.auradsp_set_param(handle, b'spatial.room', ctypes.byref(f32(0.7)), 4)
        dll.auradsp_set_param(handle, b'spatial.mix', ctypes.byref(f32(1.0)), 4)
        dll.auradsp_set_param(handle, b'spatial.autogain', ctypes.byref(i32(0)), 4)

    handle = dll.auradsp_create(SR, BLOCK)
    assert handle, 'create failed'
    configure(handle)
    source = (ctypes.c_float * (BLOCK * 8))()
    output = (ctypes.c_float * (BLOCK * 8))()
    for i in range(BLOCK):
        for c in range(8):
            source[i * 8 + c] = 0.1 * math.sin(2.0 * math.pi * 440.0 * i / SR)
    for _ in range(12):
        dll.auradsp_process(handle, source, output, BLOCK)
    start = time.perf_counter()
    for _ in range(120):
        dll.auradsp_process(handle, source, output, BLOCK)
    average_ms = (time.perf_counter() - start) * 1000.0 / 120.0
    finite = all(math.isfinite(v) and abs(v) < 10.0 for v in output)
    dll.auradsp_destroy(handle)

    high = dll.auradsp_create(192000.0, BLOCK)
    assert high, 'create failed'
    configure(high)
    high_source = (ctypes.c_float * (BLOCK * 8))()
    high_output = (ctypes.c_float * (BLOCK * 8))()
    for step in range(32):
        values = (f32(-180.0 + step * 360.0 / 31.0), f32((step % 8) / 7.0),
                  f32(0.5 + (step % 5) * 0.2), f32(-12.0 + (step % 7) * 3.0))
        for pid, value in zip((b'spatial.headazim', b'spatial.room',
                               b'spatial.width', b'spatial.outgain'), values):
            dll.auradsp_set_param(high, pid, ctypes.byref(value), 4)
        for i in range(BLOCK):
            for c in range(8):
                high_source[i * 8 + c] = 0.1 * math.sin(2.0 * math.pi * 440.0 * i / 192000.0)
        dll.auradsp_process(high, high_source, high_output, BLOCK)
        if not all(math.isfinite(v) and abs(v) < 10.0 for v in high_output):
            finite = False
    dll.auradsp_destroy(high)
    return average_ms, finite


def far_ear_first_arrival(idx, ch=6):
    """远耳首达样本数：近/远共用一组 pinna 状态时，远耳会在 0 就被近耳残留
    点亮（实测 ITD 被削成 0），本函数把 ITD 线索钉成可比对的数字。"""
    h = make(ch, binaural=1, head=0.0, mix=1.0, mode=0, room=0.0)
    left, right = [], []
    for b in range(4):
        buf = (ctypes.c_float * (BLOCK * ch))()
        if b == 0:
            buf[idx] = 0.5
        out = (ctypes.c_float * (BLOCK * ch))()
        dll.auradsp_process(h, buf, out, BLOCK)
        for i in range(BLOCK):
            left.append(out[i * ch + 0])
            right.append(out[i * ch + 1])
    dll.auradsp_destroy(h)

    def first(xs, thr=1e-5):
        for i, v in enumerate(xs):
            if abs(v) > thr:
                return i
        return -1

    return first(left), first(right)


def itd_samples(degrees, sr=SR):
    """与引擎 spatial_itd_samples 同式：折叠到 [0,90] 后 Woodworth。"""
    absolute = abs(degrees)
    folded = min(absolute, 180.0 - absolute)
    th = math.radians(folded)
    return (0.0875 / 343.0) * (th + math.sin(th)) * sr


def check_far_ear_itd():
    for name, idx, expect_far_left in (
            ('SR 110deg', 5, True), ('SL 110deg', 4, False)):
        l0, r0 = far_ear_first_arrival(idx)
        itd = itd_samples(110.0)
        far_first = l0 if expect_far_left else r0
        near_first = r0 if expect_far_left else l0
        check(name + ' near ear starts immediately', 0 <= near_first <= 2,
              'near=%d' % near_first)
        check(name + ' far ear waits for ITD', far_first >= itd - 2.0,
              'far=%d expected>=%.1f (crosstalk leak)' % (far_first, itd - 2.0))


check_far_ear_itd()

average_ms, spatial_finite = spatial_runtime_and_high_rate_sweep()
check('8ch 48k spatial chain averages <1ms', average_ms < 1.0,
      'average=%.4fms' % average_ms)
check('192k full spatial parameter sweep stays finite', spatial_finite)

# ---- Phase 2：用户 HRIR 导入（不依赖第三方数据，合成 impulse profile）----
print("\n=== user HRIR import ===")


def hrtf_impulse_handle(tap, dirs, left_taps, right_taps, taps=16):
    h = make(6, binaural=1, room=0.0, mix=1.0)
    rc = load_hrir(h, dirs, left_taps, right_taps, taps, SR)
    check('hrtf_load accepted synthetic profile', rc == 0, 'rc=%d' % rc)
    dll.auradsp_set_param(h, b'spatial.hrtf', ctypes.byref(i32(1)), 4)
    return h


def hrtf_first_nonzero(h, ch, idx, frames=BLOCK):
    left, right = [], []
    buf = (ctypes.c_float * (frames * ch))()
    buf[idx] = 0.5
    out = (ctypes.c_float * (frames * ch))()
    dll.auradsp_process(h, buf, out, frames)
    for i in range(frames):
        left.append(out[i * ch + 0])
        right.append(out[i * ch + 1])

    def first(xs):
        for i, v in enumerate(xs):
            if abs(v) > 1e-5:
                return i
        return -1

    return first(left), first(right)


# C 中置方向：参数化路径首达在 0 采样；导入 tap10 后应整体延迟到 10。
h_par = make(6, binaural=1, room=0.0, mix=1.0)
p_l, p_r = hrtf_first_nonzero(h_par, 6, 2)
dll.auradsp_destroy(h_par)
taps = 16
left = [0.0] * taps
right = [0.0] * taps
left[10] = 1.0
right[10] = 1.0
h_h = hrtf_impulse_handle(10, [0.0, 0.0], left, right, taps)
h_l, h_r = hrtf_first_nonzero(h_h, 6, 2)
check('parametric path first arrival at 0', p_l == 0 and p_r == 0,
      'L=%d R=%d' % (p_l, p_r))
check('imported HRIR replaces parametric delay (first arrival 10)',
      h_l == 10 and h_r == 10, 'L=%d R=%d' % (h_l, h_r))

# 方向选择：只有 -110 方向，L 有 impulse、R 全零；SL 必须只进左耳。
dirs2 = [-110.0, 0.0]
l2 = [0.0] * taps
r2 = [0.0] * taps
l2[2] = 1.0
h_dir = hrtf_impulse_handle(2, dirs2, l2, r2, taps)


def hrtf_channel_energy(h, ch, idx, frames=BLOCK * 8):
    el = er = 0.0
    buf = (ctypes.c_float * (frames * ch))()
    buf[idx] = 0.5
    out = (ctypes.c_float * (frames * ch))()
    dll.auradsp_process(h, buf, out, frames)
    for i in range(frames):
        el += out[i * ch + 0] ** 2
        er += out[i * ch + 1] ** 2
    return el, er


sl_l, sl_r = hrtf_channel_energy(h_dir, 6, 4)
check('HRIR direction selection steers SL to left',
      sl_l > sl_r * 2.0, 'L=%.3e R=%.3e' % (sl_l, sl_r))
dll.auradsp_destroy(h_dir)

# clear 在下一次 process 生效；之后回退参数化首达。
dll.auradsp_hrtf_clear(h_h)
h_l2, h_r2 = hrtf_first_nonzero(h_h, 6, 2)
check('hrtf_clear falls back to parametric', h_l2 == 0 and h_r2 == 0,
      'L=%d R=%d' % (h_l2, h_r2))
dll.auradsp_destroy(h_h)

h_bad = make(6, binaural=1)
bad_rc = load_hrir(h_bad, [0.0, 0.0], [0.0] * 4, [0.0] * 4, 4)
dll.auradsp_destroy(h_bad)
check('hrtf_load rejects invalid taps', bad_rc != 0, 'rc=%d' % bad_rc)

# ---- W-07（第 8 轮）：矩阵多声道 + 扬声器目标下 HRIR 必须生效 ----
print()
print("=== matrix speaker target HRIR ===")


def matrix_speaker_hrir(enable_hrtf):
    h = make(8, binaural=0, mode=0, output=2, room=0.0, mix=1.0, motion=0)
    if enable_hrtf:
        taps3 = 16
        left3 = [0.0] * taps3
        right3 = [0.0] * taps3
        left3[10] = 1.0
        right3[10] = 1.0
        rc = load_hrir(h, [0.0, 0.0], left3, right3, taps3, SR)
        check('matrix speaker HRIR load accepted', rc == 0, 'rc=%d' % rc)
        dll.auradsp_set_param(h, b'spatial.hrtf', ctypes.byref(i32(1)), 4)
    frames = 8
    outs = []
    n0 = 0
    for b in range(frames):
        buf = (ctypes.c_float * (BLOCK * 8))()
        for i in range(BLOCK):
            v = 0.25 * math.sin(2 * math.pi * 440.0 * (n0 + i) / SR)
            buf[i * 8 + 0] = v
            buf[i * 8 + 1] = v
        out = (ctypes.c_float * (BLOCK * 8))()
        dll.auradsp_process(h, buf, out, BLOCK)
        if b == frames - 1:
            outs = [out[i] for i in range(BLOCK * 8)]
        n0 += BLOCK
    dll.auradsp_destroy(h)
    return outs


hrtf_off = matrix_speaker_hrir(False)
hrtf_on = matrix_speaker_hrir(True)
diff_rms = math.sqrt(sum((a - b) ** 2 for a, b in zip(hrtf_off, hrtf_on)) /
                     max(1, len(hrtf_off)))
on_rms = math.sqrt(sum(v * v for v in hrtf_on) / max(1, len(hrtf_on)))
check('matrix 8ch speaker target: HRIR on changes output',
      math.isfinite(diff_rms) and diff_rms > 1e-3 and on_rms > 1e-4,
      'diff_rms=%.6f on_rms=%.6f' % (diff_rms, on_rms))

# ---- RV18-ENG-24：5.1.2 已移除，引擎拒绝 channels.layout=1 ----
print("\n=== channels.layout retired ===")


def set_param_i(h, name, value):
    return dll.auradsp_set_param(
        h, name.encode(), ctypes.byref(i32(value)), 4)


def height_energy(h, idx):
    buf = (ctypes.c_float * (BLOCK * 8))()
    out = (ctypes.c_float * (BLOCK * 8))()
    buf[idx] = 0.5
    dll.auradsp_process(h, buf, out, BLOCK)
    el = er = 0.0
    for i in range(BLOCK):
        el += out[i * 8] ** 2
        er += out[i * 8 + 1] ** 2
    return el, er


h512 = make(8, binaural=1, mode=1, room=0.0, mix=1.0)
check('channels.layout=1 rejected with 8ch discrete',
      set_param_i(h512, 'channels.layout', 1) != 0)
check('channels.layout=0 accepted',
      set_param_i(h512, 'channels.layout', 0) == 0)
dll.auradsp_destroy(h512)

h6 = make(6, binaural=1, mode=1)
check('channels.layout=1 rejected with 6ch',
      set_param_i(h6, 'channels.layout', 1) != 0)
dll.auradsp_destroy(h6)
h_mx = make(8, binaural=1, mode=0)
check('channels.layout=1 rejected in matrix mode',
      set_param_i(h_mx, 'channels.layout', 1) != 0)
dll.auradsp_destroy(h_mx)


# legacy 7.1 的 BL(-150,0) 仍应选 (-150,0) HRIR profile。
def hrtf_legacy_choice():
    hh = make(8, binaural=1, mode=1, room=0.0, mix=1.0)
    set_param_i(hh, 'channels.layout', 0)
    taps2 = 16
    dirs = [0.0, 40.0, -150.0, 0.0]
    ll = [0.0] * (2 * taps2)
    rr = [0.0] * (2 * taps2)
    ll[2] = 1.0
    rr[taps2 + 2] = 1.0
    rc = load_hrir(hh, dirs, ll, rr, taps2, SR)
    check('legacy 7.1 HRIR load accepted', rc == 0, 'rc=%d' % rc)
    set_param_i(hh, 'spatial.hrtf', 1)
    el, er = height_energy(hh, 6)
    dll.auradsp_destroy(hh)
    return el, er


hlegacy_l, hlegacy_r = hrtf_legacy_choice()
check('legacy 7.1 keeps BL direction',
      hlegacy_r > hlegacy_l * 2.0, 'L=%.2e R=%.2e' % (hlegacy_l, hlegacy_r))

# ---- RV18-ENG 21：spatial.output 纳入几何代际，RT 块边界切换 ----
print("\n=== spatial.output geometry generation ===")


def active_geometry(h):
    g = Geometry()
    rc = dll.auradsp_get_active_geometry(h, ctypes.byref(g))
    return rc, g


def request_generation(h, ch, mode=0):
    gen = ctypes.c_uint64(0)
    rc = dll.auradsp_request_geometry(h, ch, mode, ctypes.byref(gen))
    return rc, gen.value


def process_sl_block(h, ch, expected=None, blocks=1):
    n0 = 0
    sl_acc = 0.0
    for b in range(blocks):
        buf = (ctypes.c_float * (BLOCK * ch))()
        for i in range(BLOCK):
            buf[i * ch + 4] = 0.25 * math.sin(
                2 * math.pi * 440.0 * (n0 + i) / SR)
        out = (ctypes.c_float * (BLOCK * ch))()
        if expected is None:
            dll.auradsp_process(h, buf, out, BLOCK)
        else:
            if dll.auradsp_process_geometry(
                    h, buf, out, BLOCK, ctypes.byref(expected)) != 0:
                return None
        if b >= blocks - 1:
            for i in range(BLOCK):
                sl_acc += out[i * ch + 4] ** 2
        n0 += BLOCK
    return math.sqrt(sl_acc / BLOCK)


hgeo = make(6, binaural=1, mode=0, output=0, room=0.0, mix=1.0)
sl_folded = process_sl_block(hgeo, 6, blocks=2)
check('output geometry: binaural fold zeros SL before switch',
      sl_folded is not None and sl_folded < 1e-5,
      'sl=%.3e' % (sl_folded if sl_folded is not None else -1.0))
rc0, g0 = active_geometry(hgeo)
check('output geometry: initial active snapshot readable',
      rc0 == 0 and g0.generation != 0 and g0.channels == 6 and g0.mode == 0,
      'rc=%d gen=%d ch=%d mode=%d' % (rc0, g0.generation, g0.channels, g0.mode))
check('output geometry: spatial.output=2 accepted',
      set_param_i(hgeo, 'spatial.output', 2) == 0)
out_pending = i32(0)
check('output geometry: getter returns pending output immediately',
      dll.auradsp_get_param(hgeo, b'spatial.output',
                            ctypes.byref(out_pending), 4) == 0 and
      out_pending.value == 2,
      'got=%d' % out_pending.value)
rc_before, g_before = active_geometry(hgeo)
check('output geometry: active generation unchanged before block',
      rc_before == 0 and g_before.generation == g0.generation,
      'before=%d after=%d' % (g0.generation, g_before.generation))
rc_req, g_pending = request_generation(hgeo, 6, 0)
check('output geometry: output change advances pending generation',
      rc_req == 0 and g_pending > g0.generation,
      'rc=%d gen=%d' % (rc_req, g_pending))
sl_old = process_sl_block(hgeo, 6, expected=g0)
check('output geometry: expected old generation keeps old output',
      sl_old is not None and sl_old < 1e-5,
      'sl=%.3e' % (sl_old if sl_old is not None else -1.0))
rc_old, g_old = active_geometry(hgeo)
check('output geometry: old expected does not activate pending',
      rc_old == 0 and g_old.generation == g0.generation,
      'active=%d expected=%d' % (g_old.generation, g0.generation))
g_new = Geometry(g_pending, 6, 0)
sl_new = process_sl_block(hgeo, 6, expected=g_new)
check('output geometry: expected new generation switches output at block',
      sl_new is not None and sl_new > 0.01,
      'sl=%.3e' % (sl_new if sl_new is not None else -1.0))
rc_new, g_active = active_geometry(hgeo)
check('output geometry: active generation follows new block',
      rc_new == 0 and g_active.generation == g_pending,
      'active=%d pending=%d' % (g_active.generation, g_pending))
rc_same, g_same = request_generation(hgeo, 6, 0)
check('output geometry: same output does not manufacture new generation',
      rc_same == 0 and g_same == g_pending,
      'same=%d pending=%d' % (g_same, g_pending))
check('output geometry: channels.layout=1 rejected',
      set_param_i(hgeo, 'channels.layout', 1) != 0)
rc_rej, g_rej = request_generation(hgeo, 6, 0)
check('output geometry: rejected layout does not consume generation',
      rc_rej == 0 and g_rej == g_pending,
      'after_reject=%d pending=%d' % (g_rej, g_pending))
check('output geometry: channels.layout=0 accepted',
      set_param_i(hgeo, 'channels.layout', 0) == 0)
rc_zero, g_zero = request_generation(hgeo, 6, 0)
check('output geometry: layout=0 no-op does not advance generation',
      rc_zero == 0 and g_zero == g_pending,
      'after_zero=%d pending=%d' % (g_zero, g_pending))
dll.auradsp_destroy(hgeo)

print('\n' + ('SPATIAL BINAURAL FAILURES: ' + str(FAIL) if FAIL
             else 'spatial binaural: all checks passed'))
sys.exit(1 if FAIL else 0)
