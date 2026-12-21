"""smoke_dyneq.py — 全参数动态EQ验收。

验收标准：
  1. 总开关关 → 直通（基频残差 <0.5%）。
  2. Mid 静态 +6dB（range=0）→ 基频 ≈x2；带外（200Hz）基本不动。
  3. 动态：range=12/threshold=-30，大声 1kHz 被压（<-1dB），小声不压，错频段不压。
  4. Low/High shelf 静态增益方向正确。
  5. set/get 回读对称 + 钳位。
  6. graph.effects 注册表含 dyneq（22 项，2048 缓冲不断尾；2026-12-18 新增 deesser）。
"""
import ctypes
import json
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


def run_sine(freq, amp, blocks=40):
    n0 = 0
    ys = []
    for b in range(blocks):
        buf = (ctypes.c_float * (BLOCK * 2))()
        for i in range(BLOCK):
            s = amp * math.sin(2 * math.pi * freq * (n0 + i) / SR)
            buf[i * 2] = s
            buf[i * 2 + 1] = s
        out = (ctypes.c_float * (BLOCK * 2))()
        dll.auradsp_process(h, buf, out, BLOCK)
        n0 += BLOCK
        if b >= blocks - 8:
            for i in range(BLOCK):
                ys.append(out[i * 2])
    return ys


def gz(ys, f):
    n = len(ys)
    w = 2 * math.pi * f / SR
    cw, sw = math.cos(w), math.sin(w)
    s0 = s1 = s2 = 0.0
    for y in ys:
        s0 = y + 2 * cw * s1 - s2
        s2 = s1
        s1 = s0
    return ((cw * s1 - s2) ** 2 + (sw * s1) ** 2) / (n * n)


def fund(ys, f):
    return math.sqrt(gz(ys, f)) * 2


# 0. 回读 + 钳位
check('enable set/get', set_i('dyneq.enable', 1) == 0 and get_i('dyneq.enable') == (0, 1))
check('attack set/get', set_f('dyneq.attack', 5.0) == 0 and abs(get_f('dyneq.attack')[1] - 5.0) < 1e-6)
check('release set/get+clamp', set_f('dyneq.release', 200.0) == 0 and abs(get_f('dyneq.release')[1] - 200.0) < 1e-6 and
      set_f('dyneq.release', 5.0) == 0 and abs(get_f('dyneq.release')[1] - 10.0) < 1e-6 and
      set_f('dyneq.release', 99999.0) == 0 and abs(get_f('dyneq.release')[1] - 1000.0) < 1e-6)
set_f('dyneq.release', 120.0)  # 复位默认，避免污染下游动态断言
set_f('dyneq.mid.freq', 99999.0)
check('mid freq clamp 99999->8000', abs(get_f('dyneq.mid.freq')[1] - 8000.0) < 1e-3)
set_f('dyneq.low.q', 9.0)
check('low q clamp 9->2 (shelf)', abs(get_f('dyneq.low.q')[1] - 2.0) < 1e-6)
set_f('dyneq.high.range', 99.0)
check('high range clamp 99->24', abs(get_f('dyneq.high.range')[1] - 24.0) < 1e-6)
# 三缺口参数：low.threshold / high.q / high.threshold set/get+钳位
set_f('dyneq.low.threshold', -30.0)
check('low.threshold set/get', abs(get_f('dyneq.low.threshold')[1] + 30.0) < 1e-6)
set_f('dyneq.low.threshold', 99.0)
check('low.threshold clamp 99->0', abs(get_f('dyneq.low.threshold')[1]) < 1e-6)
set_f('dyneq.high.q', 1.2)
check('high.q set/get', abs(get_f('dyneq.high.q')[1] - 1.2) < 1e-6)
set_f('dyneq.high.q', 99.0)
check('high.q clamp 99->2', abs(get_f('dyneq.high.q')[1] - 2.0) < 1e-6)
set_f('dyneq.high.threshold', -50.0)
check('high.threshold set/get', abs(get_f('dyneq.high.threshold')[1] + 50.0) < 1e-6)
set_f('dyneq.high.threshold', -99.0)
check('high.threshold clamp -99->-60', abs(get_f('dyneq.high.threshold')[1] + 60.0) < 1e-6)
set_f('dyneq.mid.threshold', -99.0)
check('mid thr clamp -99->-60', abs(get_f('dyneq.mid.threshold')[1] + 60.0) < 1e-6)
set_i('dyneq.enable', 0)

# 1. 总开关关 → 直通
ys = run_sine(1000.0, 0.2)
f0 = fund(ys, 1000.0)
check('disabled passthrough', abs(f0 - 0.2) < 0.005, 'fund=%.4f' % f0)

# 2. Mid 静态 +6dB（range=0），带内提升，带外不动
set_i('dyneq.enable', 1)
set_i('dyneq.mid.enable', 1)
set_f('dyneq.mid.freq', 1000.0)
set_f('dyneq.mid.q', 1.0)
set_f('dyneq.mid.gain', 6.0)
set_f('dyneq.mid.range', 0.0)
f_in = fund(run_sine(1000.0, 0.2), 1000.0)
check('static +6dB in-band', abs(f_in - 0.4) < 0.02, 'fund=%.4f' % f_in)
f_out = fund(run_sine(200.0, 0.2), 200.0)
check('static out-of-band untouched', abs(f_out - 0.2) < 0.02, 'fund=%.4f' % f_out)

# 3. 动态：range=12/threshold=-30，大声压，静音/错频段不压
set_f('dyneq.mid.gain', 0.0)
set_f('dyneq.mid.range', 12.0)
set_f('dyneq.mid.threshold', -30.0)
f_loud = fund(run_sine(1000.0, 0.3), 1000.0)
check('dyn loud cut (>1dB)', f_loud < 0.3 * 0.891, 'fund=%.4f' % f_loud)
f_quiet = fund(run_sine(1000.0, 0.01), 1000.0)
check('dyn quiet untouched', abs(f_quiet - 0.01) < 0.002, 'fund=%.5f' % f_quiet)
f_wrong = fund(run_sine(200.0, 0.3), 200.0)
check('dyn wrong-band untouched', abs(f_wrong - 0.3) < 0.02, 'fund=%.4f' % f_wrong)

# 4. Low/High shelf 静态方向
set_i('dyneq.mid.enable', 0)
set_i('dyneq.low.enable', 1)
set_f('dyneq.low.freq', 120.0)
set_f('dyneq.low.gain', 6.0)
set_f('dyneq.low.range', 0.0)
f_low = fund(run_sine(100.0, 0.2), 100.0)
check('low shelf boosts lows', f_low > 0.2 * 1.5, 'fund=%.4f' % f_low)
set_i('dyneq.low.enable', 0)
set_i('dyneq.high.enable', 1)
set_f('dyneq.high.freq', 6000.0)
set_f('dyneq.high.gain', 6.0)
set_f('dyneq.high.range', 0.0)
f_high = fund(run_sine(8000.0, 0.2), 8000.0)
check('high shelf boosts highs', f_high > 0.2 * 1.5, 'fund=%.4f' % f_high)
set_i('dyneq.high.enable', 0)

# 5. 段开关关 → 该段直通（总开关开着）
set_i('dyneq.mid.enable', 0)
f_off = fund(run_sine(1000.0, 0.2), 1000.0)
check('band off passthrough', abs(f_off - 0.2) < 0.01, 'fund=%.4f' % f_off)

# 6. graph.effects 注册表含 dyneq（2048 缓冲；1024 会拿 E_PARAM 防断尾；
#    死占位 vdc 已删，现为 20 项）
buf = ctypes.create_string_buffer(2048)
rc = dll.auradsp_get_param(h, b'graph.effects', buf, 2048)
check('graph.effects rc', rc == 0, 'rc=%d' % rc)
try:
    reg = json.loads(buf.value.decode('utf-8'))
    ids = [e['id'] for e in reg]
    check('graph.effects 22 entries', len(reg) == 22, 'n=%d' % len(reg))
    check('graph.effects has dyneq', 'dyneq' in ids)
    check('graph.effects has spatial', 'spatial' in ids)
    check('graph.effects has deesser', 'deesser' in ids)
    check('graph.effects no dead vdc', 'vdc' not in ids)
    dy = [e for e in reg if e['id'] == 'dyneq'][0]
    check('dyneq exposed tier1', dy.get('exposed') is True and dy.get('tier') == 1, str(dy))
except (ValueError, KeyError, IndexError) as ex:
    check('graph.effects valid JSON', False, str(ex))
small = ctypes.create_string_buffer(1024)
check('graph.effects 1024 rejected (no truncation)', dll.auradsp_get_param(h, b'graph.effects', small, 1024) != 0)

# 7. 低采样率 Nyquist 钳位：Mid/High 的 ABI 上限仍为 8k/20k，
#    但设备率低于 40k/16k 时不能直接拿去算 RBJ 系数。
def low_rate_stability(sr, channels):
    block = 256
    handle = dll.auradsp_create(sr, block)
    if not handle:
        return False, 'create failed'

    def put_i(pid, value):
        return dll.auradsp_set_param(handle, pid.encode(), ctypes.byref(i32(value)), 4)

    def put_f(pid, value):
        return dll.auradsp_set_param(handle, pid.encode(), ctypes.byref(f32(value)), 4)

    try:
        put_i('channels.count', channels)
        put_i('channels.mode', 1 if channels > 2 else 0)
        put_i('limiter.enable', 0)
        put_i('dyneq.enable', 1)
        put_i('dyneq.mid.enable', 1)
        put_i('dyneq.high.enable', 1)
        put_f('dyneq.mid.freq', 8000.0)
        put_f('dyneq.high.freq', 20000.0)
        put_f('dyneq.mid.gain', 3.0)
        put_f('dyneq.high.gain', 3.0)
        put_f('dyneq.mid.range', 0.0)
        put_f('dyneq.high.range', 0.0)
        freq = min(1000.0, sr * 0.1)
        peak = 0.0
        energy = 0.0
        n0 = 0
        for _ in range(120):
            buf = (ctypes.c_float * (block * channels))()
            out = (ctypes.c_float * (block * channels))()
            for i in range(block):
                sample = 0.05 * math.sin(2 * math.pi * freq * (n0 + i) / sr)
                for c in range(channels):
                    buf[i * channels + c] = sample
            dll.auradsp_process(handle, buf, out, block)
            n0 += block
            for value in out:
                if not math.isfinite(value):
                    return False, 'non-finite output'
                peak = max(peak, abs(value))
                energy += value * value
        return peak < 0.5 and energy > 1e-6, 'peak=%.4f rms=%.4f' % (
            peak, math.sqrt(energy / (block * channels * 120)))
    finally:
        dll.auradsp_destroy(handle)


for sr in (8000, 11025, 16000, 22050, 24000, 32000, 40000):
    for channels in (2, 4):
        ok, detail = low_rate_stability(float(sr), channels)
        check('low-rate dyneq stable at %dHz/%dch' % (sr, channels), ok, detail)

def fresh_dyneq_handle(channels=2):
    handle = dll.auradsp_create(SR, BLOCK)
    assert handle, 'create failed'
    def put_i(pid, value):
        return dll.auradsp_set_param(handle, pid.encode(), ctypes.byref(i32(value)), 4)
    def put_f(pid, value):
        return dll.auradsp_set_param(handle, pid.encode(), ctypes.byref(f32(value)), 4)
    put_i('channels.count', channels)
    put_i('channels.mode', 1 if channels > 2 else 0)
    for pid in ('limiter.enable', 'gate.enable', 'filter.enable', 'shelf.enable',
                'bass.enable', 'eq.enable', 'tube.enable', 'comp.enable',
                'arbmag.enable', 'crossfeed.enable', 'stereo.enable',
                'convolver.enable', 'ddc.enable', 'liveprog.enable',
                'exciter.enable', 'loudness.enable', 'haas.enable', 'spatial.enable'):
        put_i(pid, 0)
    put_i('reverb.preset', -1)
    put_f('post.gain', 0.0)
    put_i('dyneq.enable', 1)
    return handle, put_i, put_f


def dynamic_shelf_amp(band, freq):
    handle, put_i, put_f = fresh_dyneq_handle()
    for name in ('low', 'mid', 'high'):
        put_i('dyneq.%s.enable' % name, 1 if name == band else 0)
    put_f('dyneq.%s.freq' % band, 120.0 if band == 'low' else 6000.0)
    put_f('dyneq.%s.gain' % band, 0.0)
    put_f('dyneq.%s.range' % band, 12.0)
    put_f('dyneq.%s.threshold' % band, -30.0)
    n0 = 0
    samples = []
    for block in range(60):
        buf = (ctypes.c_float * (BLOCK * 2))()
        out = (ctypes.c_float * (BLOCK * 2))()
        for i in range(BLOCK):
            s = 0.3 * math.sin(2.0 * math.pi * freq * (n0 + i) / SR)
            buf[i * 2] = s
            buf[i * 2 + 1] = s
        dll.auradsp_process(handle, buf, out, BLOCK)
        n0 += BLOCK
        if block >= 50:
            samples.extend(out[i * 2] for i in range(BLOCK))
    dll.auradsp_destroy(handle)
    return fund(samples, freq)


def mc_pair_output(neighbor_hot):
    handle, put_i, put_f = fresh_dyneq_handle(8)
    put_i('dyneq.low.enable', 0)
    put_i('dyneq.mid.enable', 1)
    put_i('dyneq.high.enable', 0)
    put_i('dyneq.channels', 0x03)
    put_f('dyneq.mid.freq', 1000.0)
    put_f('dyneq.mid.gain', 0.0)
    put_f('dyneq.mid.range', 12.0)
    put_f('dyneq.mid.threshold', -30.0)
    last = None
    for block in range(60):
        buf = (ctypes.c_float * (BLOCK * 8))()
        out = (ctypes.c_float * (BLOCK * 8))()
        for i in range(BLOCK):
            n = block * BLOCK + i
            buf[i * 8] = 0.01 * math.sin(2.0 * math.pi * 1000.0 * n / SR)
            buf[i * 8 + 1] = (0.3 * math.sin(2.0 * math.pi * 1000.0 * n / SR)
                              if neighbor_hot else 0.0)
        dll.auradsp_process(handle, buf, out, BLOCK)
        last = [out[i * 8] for i in range(BLOCK)]
    dll.auradsp_destroy(handle)
    return last


def mc_dyneq_empty_mask_gr():
    handle, put_i, put_f = fresh_dyneq_handle(8)
    put_i('dyneq.low.enable', 0)
    put_i('dyneq.mid.enable', 1)
    put_i('dyneq.high.enable', 0)
    put_i('dyneq.channels', 0x03)
    put_f('dyneq.mid.freq', 1000.0)
    put_f('dyneq.mid.gain', 0.0)
    put_f('dyneq.mid.range', 12.0)
    put_f('dyneq.mid.threshold', -30.0)
    for _ in range(40):
        buf = (ctypes.c_float * (BLOCK * 8))()
        out = (ctypes.c_float * (BLOCK * 8))()
        for i in range(BLOCK):
            s = 0.3 * math.sin(2.0 * math.pi * 1000.0 * i / SR)
            buf[i * 8] = s
            buf[i * 8 + 1] = s
        dll.auradsp_process(handle, buf, out, BLOCK)
    before_value = f32(0)
    dll.auradsp_get_param(handle, b'gr.dyneq.b2', ctypes.byref(before_value), 4)
    before = before_value.value
    put_i('dyneq.channels', 0)
    dll.auradsp_process(handle, buf, out, BLOCK)
    after_value = f32(0)
    dll.auradsp_get_param(handle, b'gr.dyneq.b2', ctypes.byref(after_value), 4)
    after = after_value.value
    dll.auradsp_destroy(handle)
    return before, after


low_60 = dynamic_shelf_amp('low', 60.0)
low_1k = dynamic_shelf_amp('low', 1000.0)
high_1k = dynamic_shelf_amp('high', 1000.0)
high_12k = dynamic_shelf_amp('high', 12000.0)
check('dynamic low shelf attenuates its passband', low_60 < 0.15,
      '60Hz=%.4f' % low_60)
check('dynamic low shelf leaves upper band intact', low_1k > 0.28,
      '1kHz=%.4f' % low_1k)
check('dynamic high shelf leaves lower band intact', high_1k > 0.28,
      '1kHz=%.4f' % high_1k)
check('dynamic high shelf attenuates its passband', high_12k < 0.15,
      '12kHz=%.4f' % high_12k)
gr_before, gr_after = mc_dyneq_empty_mask_gr()
check('MC empty dyneq mask clears GR', gr_before > 0.1 and gr_after == 0.0,
      'before=%.4f after=%.4f' % (gr_before, gr_after))
pair_quiet = mc_pair_output(False)
pair_hot = mc_pair_output(True)
pair_link_dev = math.sqrt(sum((a - b) ** 2 for a, b in zip(pair_quiet, pair_hot)) /
                          len(pair_quiet))
check('MC dyneq standard pairs share detection', pair_link_dev > 1e-4,
      'rms_dev=%.6g' % pair_link_dev)


def extreme_shelf_output():
    """复核（2026-12-17）：q=2.0 + range=24 + gain=0 曾使 RBJ 被开方数为负，
    sqrt(NaN) 污染 dyn_z 后被链尾守卫清零 → 全静音。修复后必须保持有限输出。"""
    handle, put_i, put_f = fresh_dyneq_handle()
    put_i('dyneq.low.enable', 1)
    put_f('dyneq.low.freq', 120.0)
    put_f('dyneq.low.q', 2.0)
    put_f('dyneq.low.range', 24.0)
    put_f('dyneq.low.gain', 0.0)
    put_f('dyneq.low.threshold', -30.0)
    ys = []
    n0 = 0
    for _ in range(20):
        buf = (ctypes.c_float * (BLOCK * 2))()
        out = (ctypes.c_float * (BLOCK * 2))()
        for i in range(BLOCK):
            s = 0.3 * math.sin(2.0 * math.pi * 120.0 * (n0 + i) / SR)
            buf[i * 2] = s
            buf[i * 2 + 1] = s
        dll.auradsp_process(handle, buf, out, BLOCK)
        n0 += BLOCK
        ys.extend(out[i * 2] for i in range(BLOCK))
    dll.auradsp_destroy(handle)
    return ys


extreme_ys = extreme_shelf_output()
extreme_peak = max(abs(v) for v in extreme_ys)
check('extreme shelf params keep output finite (no NaN silence)',
      all(math.isfinite(v) for v in extreme_ys) and extreme_peak > 0.01,
      'peak=%.4g' % extreme_peak)

dll.auradsp_destroy(h)

print()
if FAIL:
    print('DYNEQ FAILURES:', FAIL)
    sys.exit(1)
print('dyneq: all checks passed')
