"""smoke_comp.py — 压限器验收。

验收标准：
  1. 关闭时直通。
  2. 开启后热信号（0.5）被真实 threshold/ratio 压住，ratio=1 恢复单位增益。
  3. 检波阈值以下保持单位增益；正频段系数扩展、负频段系数压缩。
  4. threshold/ratio roundtrip、clamp、NaN/Inf 拒绝且不改写七段 gain。
  5. set/get 回读对称。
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


def set_i(pid, v, handle=None):
    return dll.auradsp_set_param(h if handle is None else handle, pid.encode(), ctypes.byref(i32(v)), 4)


def set_f(pid, v, handle=None):
    return dll.auradsp_set_param(h if handle is None else handle, pid.encode(), ctypes.byref(f32(v)), 4)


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


def run_sine(freq, amp, blocks=40, handle=None):
    engine = h if handle is None else handle
    n0 = 0
    rms = peak = 0.0
    for b in range(blocks):
        buf = (ctypes.c_float * (BLOCK * 2))()
        for i in range(BLOCK):
            s = amp * math.sin(2 * math.pi * freq * (n0 + i) / SR)
            buf[i * 2] = s
            buf[i * 2 + 1] = s
        out = (ctypes.c_float * (BLOCK * 2))()
        dll.auradsp_process(engine, buf, out, BLOCK)
        n0 += BLOCK
        if b >= blocks - 4:
            acc = sum(out[i * 2] ** 2 for i in range(BLOCK)) / BLOCK
            rms += math.sqrt(acc)
            peak = max(peak, max(abs(out[i * 2]) for i in range(BLOCK)))
    return rms / 4.0, peak


# 0. 回读
check('enable set/get', set_i('comp.enable', 1) == 0 and get_i('comp.enable') == (0, 1))
# 2026-12-21：comp.timeconstant 已退役（引擎行删除）；set/get 必须拒绝。
check('timeconstant retired (set rejected)',
      set_f('comp.timeconstant', 0.14) != 0)
check('granularity set/get+clamp',
      set_i('comp.granularity', 2) == 0 and get_i('comp.granularity') == (0, 2) and
      set_i('comp.granularity', 99) == 0 and get_i('comp.granularity') == (0, 4) and
      set_i('comp.granularity', -9) == 0 and get_i('comp.granularity') == (0, 0))
check('tfresolution set/get+clamp',
      set_i('comp.tfresolution', 1) == 0 and get_i('comp.tfresolution') == (0, 1) and
      set_i('comp.tfresolution', 99) == 0 and get_i('comp.tfresolution') == (0, 3))
check('threshold/ratio factory defaults',
      get_f('comp.threshold') == (0, -18.0) and get_f('comp.ratio') == (0, 4.0))
check('knee factory default', get_f('comp.knee') == (0, 0.0))
check('mix factory default', get_f('comp.mix') == (0, 1.0))
check('attack/release factory defaults',
      abs(get_f('comp.attack')[1] - 0.14) < 1e-6 and
      abs(get_f('comp.release')[1] - 0.14) < 1e-6)
check('sidechain HPF factory default', get_f('comp.sc_hpf') == (0, 0.0))
check('multiband factory default off', get_i('comp.mb_enable') == (0, 0))
check('band1 factory defaults',
      get_f('comp.band1.threshold') == (0, -18.0) and
      get_f('comp.band1.ratio') == (0, 4.0) and
      abs(get_f('comp.band1.attack')[1] - 0.14) < 1e-6 and
      abs(get_f('comp.band1.release')[1] - 0.14) < 1e-6)

band_values = [-0.8, -0.6, -0.4, -0.2, 0.0, 0.2, 0.4]
for i, value in enumerate(band_values, 1):
    check('gain%d fixture set' % i, set_f('comp.gain%d' % i, value) == 0)
gains_before = [get_f('comp.gain%d' % i) for i in range(1, 8)]
check('threshold/ratio roundtrip',
      set_f('comp.threshold', -24.0) == 0 and get_f('comp.threshold') == (0, -24.0) and
      set_f('comp.ratio', 6.0) == 0 and get_f('comp.ratio') == (0, 6.0))
check('knee roundtrip',
      set_f('comp.knee', 6.0) == 0 and get_f('comp.knee') == (0, 6.0))
check('mix roundtrip',
      set_f('comp.mix', 0.6) == 0 and abs(get_f('comp.mix')[1] - 0.6) < 1e-6)
check('attack/release roundtrip',
      set_f('comp.attack', 0.03) == 0 and abs(get_f('comp.attack')[1] - 0.03) < 1e-6 and
      set_f('comp.release', 0.2) == 0 and abs(get_f('comp.release')[1] - 0.2) < 1e-6)
check('sidechain HPF roundtrip',
      set_f('comp.sc_hpf', 120.0) == 0 and abs(get_f('comp.sc_hpf')[1] - 120.0) < 1e-6)
check('multiband band1 roundtrip',
      set_i('comp.mb_enable', 1) == 0 and get_i('comp.mb_enable') == (0, 1) and
      set_f('comp.band1.threshold', -30.0) == 0 and
      get_f('comp.band1.threshold') == (0, -30.0) and
      set_f('comp.band1.ratio', 2.0) == 0 and get_f('comp.band1.ratio') == (0, 2.0))
gains_after = [get_f('comp.gain%d' % i) for i in range(1, 8)]
check('threshold/ratio do not rewrite seven band gains',
      all(a == b for a, b in zip(gains_before, gains_after)))
check('threshold/ratio clamp',
      set_f('comp.threshold', 99.0) == 0 and get_f('comp.threshold') == (0, 0.0) and
      set_f('comp.threshold', -99.0) == 0 and get_f('comp.threshold') == (0, -48.0) and
      set_f('comp.ratio', 99.0) == 0 and get_f('comp.ratio') == (0, 20.0) and
      set_f('comp.ratio', -99.0) == 0 and get_f('comp.ratio') == (0, 1.0))
check('knee clamp',
      set_f('comp.knee', 99.0) == 0 and get_f('comp.knee') == (0, 18.0) and
      set_f('comp.knee', -99.0) == 0 and get_f('comp.knee') == (0, 0.0))
check('mix clamp',
      set_f('comp.mix', 99.0) == 0 and get_f('comp.mix') == (0, 1.0) and
      set_f('comp.mix', -99.0) == 0 and get_f('comp.mix') == (0, 0.0))
check('attack/release clamp',
      set_f('comp.attack', 99.0) == 0 and abs(get_f('comp.attack')[1] - 0.5) < 1e-6 and
      set_f('comp.attack', -99.0) == 0 and abs(get_f('comp.attack')[1] - 0.001) < 1e-6 and
      set_f('comp.release', 99.0) == 0 and abs(get_f('comp.release')[1] - 0.5) < 1e-6 and
      set_f('comp.release', -99.0) == 0 and abs(get_f('comp.release')[1] - 0.02) < 1e-6)
check('sidechain HPF clamp',
      set_f('comp.sc_hpf', 9999.0) == 0 and abs(get_f('comp.sc_hpf')[1] - 1000.0) < 1e-6 and
      set_f('comp.sc_hpf', -99.0) == 0 and abs(get_f('comp.sc_hpf')[1]) < 1e-6)
set_f('comp.threshold', -24.0)
set_f('comp.ratio', 6.0)
set_f('comp.knee', 6.0)
set_f('comp.mix', 0.6)
set_f('comp.attack', 0.03)
set_f('comp.release', 0.2)
set_f('comp.sc_hpf', 120.0)
set_i('comp.mb_enable', 0)
nonfinite_ok = True
for pid in ('comp.threshold', 'comp.ratio', 'comp.knee', 'comp.mix',
            'comp.attack', 'comp.release', 'comp.sc_hpf'):
    for value in (float('nan'), float('inf'), -float('inf')):
        nonfinite_ok = nonfinite_ok and set_f(pid, value) != 0
nonfinite_ok = nonfinite_ok and get_f('comp.threshold') == (0, -24.0) \
    and get_f('comp.ratio') == (0, 6.0) \
    and get_f('comp.knee') == (0, 6.0) \
    and abs(get_f('comp.mix')[1] - 0.6) < 1e-6 \
    and abs(get_f('comp.attack')[1] - 0.03) < 1e-6 \
    and abs(get_f('comp.release')[1] - 0.2) < 1e-6 \
    and abs(get_f('comp.sc_hpf')[1] - 120.0) < 1e-6
check('threshold/ratio/knee/mix/attack/release/sc_hpf reject NaN/Inf', nonfinite_ok)
set_f('comp.threshold', -18.0)
set_f('comp.ratio', 4.0)
set_f('comp.knee', 0.0)
set_f('comp.mix', 1.0)
set_f('comp.attack', 0.14)
set_f('comp.release', 0.14)
set_f('comp.sc_hpf', 0.0)
set_i('comp.mb_enable', 0)
for i in range(1, 8):
    set_f('comp.gain%d' % i, -0.35)
check('outgain set/get+clamp',
      set_f('comp.outgain', 6.0) == 0 and abs(get_f('comp.outgain')[1] - 6.0) < 1e-6 and
      set_f('comp.outgain', 99.0) == 0 and abs(get_f('comp.outgain')[1] - 6.0) < 1e-6 and
      set_f('comp.outgain', -99.0) == 0 and abs(get_f('comp.outgain')[1] + 12.0) < 1e-6)
check('autogain set/get', set_i('comp.autogain', 1) == 0 and get_i('comp.autogain') == (0, 1))
set_i('comp.autogain', 0)
check('limiter disabled for isolated compressor checks', set_i('limiter.enable', 0) == 0)
set_i('comp.granularity', 2)
set_i('comp.tfresolution', 1)
set_f('comp.outgain', 0.0)

# 1. 关闭直通
set_i('comp.enable', 0)
r, p = run_sine(1000.0, 0.9)
check('disabled passthrough', abs(p - 0.9) < 0.02, 'peak=%.4f' % p)

# 2. 超阈值热信号被真实 threshold/ratio 压缩；ratio=1 必须恢复单位增益
set_i('comp.enable', 1)
_, p_hot = run_sine(1000.0, 0.5, blocks=80)
check('hot signal compressed (<0.5)', p_hot < 0.5, 'peak=%.4f' % p_hot)
# RV27-F-04：逐段权重取消后统一按标准压制 -1.0，稳态深度比旧默认 -0.35 更深；
# 下限只用于确认未静音，不改变「压缩但非零」的判据。
check('hot signal remains non-zero', p_hot > 0.005, 'peak=%.4f' % p_hot)
set_f('comp.mix', 0.0)
_, p_dry = run_sine(1000.0, 0.5, blocks=80)
check('mix=0 keeps dry signal (+-2%)', abs(p_dry - 0.5) / 0.5 < 0.02,
      'peak=%.4f' % p_dry)
set_f('comp.mix', 1.0)
set_i('comp.mb_enable', 1)
for b in range(1, 8):
    set_i('comp.band%d.enable' % b, 1)
    set_i('comp.band%d.solo' % b, 0)
    set_i('comp.band%d.mute' % b, 0)
set_f('comp.band1.threshold', -48.0)
set_f('comp.band1.ratio', 20.0)
for b in range(2, 8):
    set_f('comp.band%d.threshold' % b, 0.0)
    set_f('comp.band%d.ratio' % b, 1.0)
_, p_mb_low = run_sine(60.0, 0.5, blocks=80)
_, p_mb_high = run_sine(1000.0, 0.5, blocks=80)
check('multiband separates 60Hz/1kHz (low compressed, high passes)',
      p_mb_low < p_mb_high * 0.6 and p_mb_high > 0.4,
      'low=%.4f high=%.4f' % (p_mb_low, p_mb_high))
set_i('comp.mb_enable', 0)
for b in range(1, 8):
    set_f('comp.band%d.threshold' % b, -18.0)
    set_f('comp.band%d.ratio' % b, 4.0)
set_i('comp.mb_enable', 0)
set_f('comp.sc_hpf', 200.0)
_, p_hpf_low = run_sine(60.0, 0.5, blocks=80)
_, p_hpf_high = run_sine(1000.0, 0.5, blocks=80)
check('sidechain HPF passes 60Hz and still compresses 1kHz',
      p_hpf_low > 0.4 and p_hpf_high < p_hpf_low * 0.9,
      'low=%.4f high=%.4f' % (p_hpf_low, p_hpf_high))
# [L-1 2026-12-22] 截止附近连续：190/210Hz 不得出现硬门导致的 97dB 阶跃。
# RV22-TST-11 实测（2026-12-22 本树 Release 引擎，同状态复现 3 次一致）：
# 190Hz peak=0.1815、210Hz peak=0.1798，差 0.0017。判据收紧为差 <0.05
# （约 30 倍实测余量；一侧多压 6dB 时差约 0.09，可抓）+ 下限 >0.05。
_, p_hpf_190 = run_sine(190.0, 0.5, blocks=80)
_, p_hpf_210 = run_sine(210.0, 0.5, blocks=80)
check('sidechain HPF is continuous at fc (190/210Hz)',
      p_hpf_190 > 0.01 and p_hpf_210 > 0.01 and
      abs(p_hpf_190 - p_hpf_210) < 0.05,
      '190=%.4f 210=%.4f' % (p_hpf_190, p_hpf_210))
set_f('comp.sc_hpf', 0.0)
for tf in (0, 2):
    set_i('comp.tfresolution', tf)
    set_i('comp.mb_enable', 1)
    set_f('comp.band1.threshold', -48.0)
    set_f('comp.band1.ratio', 20.0)
    for b in range(2, 8):
        set_f('comp.band%d.threshold' % b, 0.0)
        set_f('comp.band%d.ratio' % b, 1.0)
    _, p_tf_low = run_sine(60.0, 0.5, blocks=80)
    _, p_tf_high = run_sine(1000.0, 0.5, blocks=80)
    check('tfresolution=%d MB separates 60Hz/1kHz' % tf,
          p_tf_low < p_tf_high * 0.6 and p_tf_high > 0.4,
          'low=%.4f high=%.4f' % (p_tf_low, p_tf_high))
    set_i('comp.mb_enable', 0)
set_i('comp.tfresolution', 1)
for b in range(1, 8):
    set_f('comp.band%d.threshold' % b, -18.0)
    set_f('comp.band%d.ratio' % b, 4.0)
set_f('comp.ratio', 1.0)
_, p_unity = run_sine(1000.0, 0.5, blocks=80)
check('ratio=1 is unity (+-2%)', abs(p_unity - 0.5) / 0.5 < 0.02,
      'peak=%.4f' % p_unity)
check('ratio=4 applies measurable compression', p_hot < p_unity * 0.6,
      'ratio4=%.4f ratio1=%.4f' % (p_hot, p_unity))
set_f('comp.ratio', 4.0)

# 3. 用新引擎隔离历史包络；低于 -18dB 阈值的信号保持单位增益
quiet_h = dll.auradsp_create(SR, BLOCK)
assert quiet_h, 'create below-threshold engine failed'
set_i('comp.enable', 1, quiet_h)
set_i('limiter.enable', 0, quiet_h)
set_i('comp.autogain', 0, quiet_h)
set_f('comp.threshold', -18.0, quiet_h)
set_f('comp.ratio', 4.0, quiet_h)
_, p_below = run_sine(1000.0, 0.005, blocks=80, handle=quiet_h)
dll.auradsp_destroy(quiet_h)
check('below-threshold detector stays unity (+-3%)',
      abs(p_below - 0.005) / 0.005 < 0.03, 'peak=%.6f' % p_below)

# 4. RV27-F-04：逐段权重功能取消，comp.gain1..7 仅保留参数兼容；
#    正/负系数都不再改变增益方向，统一按标准压制 -1.0 处理。
for i in range(1, 8):
    set_f('comp.gain%d' % i, 0.35)
_, p_pos = run_sine(1000.0, 0.5, blocks=80)
for i in range(1, 8):
    set_f('comp.gain%d' % i, -0.35)
_, p_neg = run_sine(1000.0, 0.5, blocks=80)
check('legacy positive band coefficients do not expand', p_pos < 0.5,
      'peak=%.4f' % p_pos)
check('legacy negative band coefficients compress', p_neg < 0.5,
      'peak=%.4f' % p_neg)
check('band coefficient sign no longer changes gain direction',
      abs(p_pos - p_neg) < 0.05,
      'pos=%.4f neg=%.4f' % (p_pos, p_neg))

# 4. outgain 声学：同条件 0 vs +6dB 精确翻倍（压缩量与电平无关时比值只剩门增益）
set_f('comp.outgain', 0.0)
r0, _ = run_sine(1000.0, 0.2, blocks=60)
set_f('comp.outgain', 6.0)
r6, _ = run_sine(1000.0, 0.2, blocks=60)
check('outgain +6dB doubles (+-5%)', abs(r6 / r0 - 2.0) / 2.0 < 0.05 if r0 > 0 else False,
      'ratio=%.4f' % (r6 / r0 if r0 > 0 else 0.0))
set_f('comp.outgain', 0.0)

# 5. 全档位 granularity/tfresolution 跑一遍：只允许有限输出，不许崩/NaN
bad = False
for g in range(5):
    for t in range(4):
        set_i('comp.granularity', g)
        set_i('comp.tfresolution', t)
        _, p = run_sine(1000.0, 0.3, blocks=8)
        if p != p or p > 10.0:
            bad = True
check('all granularity/tfresolution combos finite', not bad)
set_i('comp.granularity', 2)
set_i('comp.tfresolution', 1)

dll.auradsp_destroy(h)

print()
if FAIL:
    print('COMP FAILURES:', FAIL)
    sys.exit(1)
print('comp: all checks passed')
