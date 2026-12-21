"""smoke_gate_deesser.py — 噪声门验收（齿音消除已独立，见 smoke_deesser.py）。

验收标准：
  1. gate 参数读回/钳位；低于阈值压静音、高于阈值直通。
  2. 链序 filter → deesser → gate：HP@80 先把 30Hz 隆隆声压低，
     门限 -20dB 下门应保持关闭（GR 高）；关掉 filter 则同一信号把门打开。
  3. Hold 保持：跌破开启阈值后按 hold 时长继续开门，再按 release 关闭。
  4. 自动增益补偿（stereo + MC）在门衰减后拉回电平。
  5. MC 掩码为空时 GR 清零。
"""
import ctypes
import math
import os
import sys

_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

DLL = EA.require_engine_lib()
SR = 48000.0
BLOCK = 128
FAIL = []


def check(name, cond, detail=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('  ' + detail if detail and not cond else ''))
    if not cond:
        FAIL.append(name)


dll = ctypes.CDLL(DLL)
dll.auradsp_create.restype = ctypes.c_void_p
dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
dll.auradsp_process.restype = ctypes.c_int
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


def make_handle(channels=2):
    h = dll.auradsp_create(SR, BLOCK)
    assert h, 'create failed'

    def si(pid, v):
        rc = dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)
        assert rc == 0, (pid, rc)
        return rc

    def sf(pid, v):
        rc = dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f32(v)), 4)
        assert rc == 0, (pid, rc)
        return rc

    for pid in ('limiter.enable', 'comp.enable', 'eq.enable', 'arbmag.enable',
                'tube.enable', 'crossfeed.enable', 'stereo.enable', 'convolver.enable',
                'ddc.enable', 'liveprog.enable', 'exciter.enable', 'loudness.enable',
                'haas.enable', 'spatial.enable', 'shelf.enable', 'filter.enable',
                'bass.enable', 'bassmono.enable', 'gate.enable', 'deesser.enable'):
        si(pid, 0)
    si('reverb.preset', -1)
    sf('post.gain', 0.0)
    if channels != 2:
        si('channels.count', channels)
        si('channels.mode', 1)
    return h, si, sf


def get_f(h, pid):
    v = f32(0)
    rc = dll.auradsp_get_param(h, pid.encode(), ctypes.byref(v), 4)
    return rc, v.value


def get_i(h, pid):
    v = i32(0)
    rc = dll.auradsp_get_param(h, pid.encode(), ctypes.byref(v), 4)
    return rc, v.value


def run_sine(h, freq, amp, blocks=30, channels=2, tail=4):
    n0 = 0
    rms = 0.0
    for b in range(blocks):
        buf = (ctypes.c_float * (BLOCK * channels))()
        out = (ctypes.c_float * (BLOCK * channels))()
        for i in range(BLOCK):
            s = amp * math.sin(2 * math.pi * freq * (n0 + i) / SR)
            for c in range(channels):
                buf[i * channels + c] = s
        dll.auradsp_process(h, buf, out, BLOCK)
        n0 += BLOCK
        if b >= blocks - tail:
            acc = sum(out[i * channels] ** 2 for i in range(BLOCK)) / BLOCK
            rms += math.sqrt(acc)
    return rms / tail


# 0) 参数钳位
h, si, sf = make_handle()
check('gate.enable set/get', si('gate.enable', 1) == 0 and get_i(h, 'gate.enable') == (0, 1))
check('threshold set/get', sf('gate.threshold', -40.0) == 0 and
      abs(get_f(h, 'gate.threshold')[1] + 40.0) < 1e-4)
sf('gate.threshold', 5.0)
check('threshold high clamp 0', abs(get_f(h, 'gate.threshold')[1]) < 1e-4)
sf('gate.threshold', -100.0)
check('threshold low clamp -60', abs(get_f(h, 'gate.threshold')[1] + 60.0) < 1e-4)
check('attack set/get', sf('gate.attack', 10.0) == 0 and
      abs(get_f(h, 'gate.attack')[1] - 10.0) < 1e-4)
check('release set/get', sf('gate.release', 100.0) == 0 and
      abs(get_f(h, 'gate.release')[1] - 100.0) < 1e-4)

# 1) 低于阈值压静音 / 高于阈值通过
sf('gate.threshold', -30.0)
sf('gate.attack', 5.0)
sf('gate.release', 50.0)
quiet = run_sine(h, 1000.0, 0.001, blocks=300)  # -60dBFS，远低于 -30；给 release 足够时间
loud = run_sine(h, 1000.0, 0.2)         # -14dBFS，高于 -30
expect = 0.2 / math.sqrt(2)
check('below threshold gated (near silence)', quiet < 0.001 * 0.02, 'rms=%.6f' % quiet)
check('above threshold passes', abs(loud - expect) / expect < 0.05,
      'rms=%.5f expect=%.5f' % (loud, expect))
dll.auradsp_destroy(h)

# 2) 链序：filter HP@80 在 gate 之前，30Hz 隆隆声不应把门打开
h, si, sf = make_handle()
si('gate.enable', 1)
sf('gate.threshold', -20.0)
sf('gate.attack', 1.0)
sf('gate.release', 10.0)
sf('gate.hold', 0.0)
sf('gate.range', -60.0)
si('filter.enable', 0)
run_sine(h, 30.0, 0.3, blocks=30)
rc, gr_no_filter = get_f(h, 'gr.gate')
si('filter.enable', 1)
si('filter.type', 0)   # HP
sf('filter.freq', 80.0)
sf('filter.q', 0.707)
run_sine(h, 30.0, 0.3, blocks=30)
rc2, gr_with_filter = get_f(h, 'gr.gate')
check('filter-off: 30Hz opens the gate (GR ~0)', rc == 0 and gr_no_filter < 1.0,
      'gr=%.3f' % gr_no_filter)
check('filter-before-gate: 30Hz stays closed (GR > 30)', rc2 == 0 and gr_with_filter > 30.0,
      'gr=%.3f' % gr_with_filter)
dll.auradsp_destroy(h)

# 3) Hold 保持（100ms）后 release 关闭
h, si, sf = make_handle()
si('gate.enable', 1)
sf('gate.threshold', -20.0)
sf('gate.attack', 1.0)
sf('gate.release', 10.0)
sf('gate.hold', 100.0)
sf('gate.range', -60.0)
n0 = 0
levels = []
for b in range(100):
    buf = (ctypes.c_float * (BLOCK * 2))()
    out = (ctypes.c_float * (BLOCK * 2))()
    amp = 0.3 if b < 8 else 0.0005      # 跌破 -20dB 阈值（-66dBFS）
    for i in range(BLOCK):
        s = amp * math.sin(2 * math.pi * 1000.0 * (n0 + i) / SR)
        buf[i * 2] = s
        buf[i * 2 + 1] = s
    dll.auradsp_process(h, buf, out, BLOCK)
    n0 += BLOCK
    levels.append(math.sqrt(sum(out[i * 2] ** 2 for i in range(BLOCK)) / BLOCK))
# 128 帧 @48k = 2.667ms/块；hold 100ms ≈ 37 块
check('hold keeps gate open after drop', levels[20] > 0.0002,
      'block20=%.6f' % levels[20])
check('hold expires then gate closes', levels[60] < 0.00005,
      'block60=%.6f' % levels[60])
dll.auradsp_destroy(h)

# 4) stereo autogain 正例：门衰减后拉回电平
def stereo_autogain(ag):
    hh, put_i, put_f = make_handle()
    put_i('gate.enable', 1)
    put_f('gate.threshold', -30.0)
    put_f('gate.attack', 1.0)
    put_f('gate.release', 10.0)
    put_f('gate.range', -40.0)
    put_i('gate.autogain', ag)
    r = run_sine(hh, 1000.0, 0.003, blocks=60)   # -50dBFS，门关闭
    dll.auradsp_destroy(hh)
    return r


ag_off = stereo_autogain(0)
ag_on = stereo_autogain(1)
check('stereo gate autogain restores level', ag_on > ag_off * 2.0,
      'off=%.6f on=%.6f' % (ag_off, ag_on))

# 5) MC 掩码空时 GR 清零 + MC autogain
h, si, sf = make_handle(channels=8)
si('gate.enable', 1)
sf('gate.threshold', -20.0)
si('gate.channels', 1)
for _ in range(20):
    buf = (ctypes.c_float * (BLOCK * 8))(*([0.03] * (BLOCK * 8)))
    out = (ctypes.c_float * (BLOCK * 8))()
    dll.auradsp_process(h, buf, out, BLOCK)
si('gate.channels', 0)
buf = (ctypes.c_float * (BLOCK * 8))(*([0.03] * (BLOCK * 8)))
out = (ctypes.c_float * (BLOCK * 8))()
dll.auradsp_process(h, buf, out, BLOCK)
rc, gr_zero = get_f(h, 'gr.gate')
check('MC empty gate mask clears GR', rc == 0 and gr_zero == 0.0, 'gr=%.6f' % gr_zero)

def mc_autogain(ag):
    hh, put_i, put_f = make_handle(channels=8)
    put_i('gate.enable', 1)
    put_f('gate.threshold', -20.0)
    put_f('gate.range', -12.0)
    put_i('gate.autogain', ag)
    vals = []
    for b in range(120):
        buf = (ctypes.c_float * (BLOCK * 8))()
        out = (ctypes.c_float * (BLOCK * 8))()
        for i in range(BLOCK):
            s = 0.03 * math.sin(2 * math.pi * 1000.0 * (b * BLOCK + i) / SR)
            for c in range(8):
                buf[i * 8 + c] = s
        dll.auradsp_process(hh, buf, out, BLOCK)
        if b >= 110:
            vals.extend(out[i * 8] for i in range(BLOCK))
    dll.auradsp_destroy(hh)
    return math.sqrt(sum(v * v for v in vals) / len(vals))


mc_off = mc_autogain(0)
mc_on = mc_autogain(1)
check('MC gate autogain restores level', mc_on > mc_off * 1.15,
      'off=%.6f on=%.6f' % (mc_off, mc_on))
dll.auradsp_destroy(h)

print()
if FAIL:
    print('GATE FAILURES:', FAIL)
    sys.exit(1)
print('gate: all checks passed')
