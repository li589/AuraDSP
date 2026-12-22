"""smoke_deesser.py — 齿音消除独立效果器验收（2026-12-18 从噪声门拆出）。

验收标准：
  1. 参数读回/钳位（freq 2000..10000、amount 0..1、threshold -48..-6 dBFS）。
  2. 独立于噪声门：gate.enable=0 时 deesser 仍然衰减 8kHz、放行 500Hz。
  3. 开/关直通对比与 amount=0 直通。
  4. 离散 MC：逐声道处理，未驱动声道不受影响（不再受 gate.channels 约束）。
  5. 与新链序（filter → deesser → gate）兼容：打开 gate 不改变 deesser 衰减量。
"""
import ctypes
import math
import os
import sys

_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

DLL = EA.resolve_engine_lib()
if not DLL:
    # 2026-12-18（审查 M-10）：缺引擎产物时按 T11 惯例整脚本 SKIP（rc=2），
    # 不得让 ctypes.CDLL(None) 在下一行以 AttributeError 冒充 FAIL。
    print('SKIP: 引擎产物不存在，跳过 deesser 冒烟')
    sys.exit(2)
SR = 48000.0
BLOCK = 256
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

    # 清空无关链路，只留被测项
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


def run_sine(h, freq, amp, blocks=24, channels=2, drive_ch=None, tail=4):
    """返回最后 tail 块的目标声道 RMS；drive_ch=None 时驱动全部声道。"""
    n0 = 0
    rms = 0.0
    for b in range(blocks):
        buf = (ctypes.c_float * (BLOCK * channels))()
        out = (ctypes.c_float * (BLOCK * channels))()
        for i in range(BLOCK):
            s = amp * math.sin(2 * math.pi * freq * (n0 + i) / SR)
            if drive_ch is None:
                for c in range(channels):
                    buf[i * channels + c] = s
            else:
                buf[i * channels + drive_ch] = s
        dll.auradsp_process(h, buf, out, BLOCK)
        n0 += BLOCK
        if b >= blocks - tail:
            acc = sum(out[i * channels + (drive_ch or 0)] ** 2 for i in range(BLOCK)) / BLOCK
            rms += math.sqrt(acc)
    return rms / tail


def run_sine_all(h, freq, amp, blocks, channels, tail=4):
    """全声道驱动，返回最后 tail 块各声道 RMS 列表。"""
    n0 = 0
    acc = [0.0] * channels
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
            for c in range(channels):
                acc[c] += math.sqrt(
                    sum(out[i * channels + c] ** 2 for i in range(BLOCK)) / BLOCK)
    return [v / tail for v in acc]


# 0) set/get + 钳位
h, si, sf = make_handle()
check('deesser.enable set/get', si('deesser.enable', 1) == 0 and get_i(h, 'deesser.enable') == (0, 1))
check('deesser.freq set/get', sf('deesser.freq', 6000.0) == 0 and
      abs(get_f(h, 'deesser.freq')[1] - 6000.0) < 1e-4)
sf('deesser.freq', 100.0)
check('deesser.freq clamp low 2000', abs(get_f(h, 'deesser.freq')[1] - 2000.0) < 1e-4)
sf('deesser.freq', 99999.0)
check('deesser.freq clamp high 10000', abs(get_f(h, 'deesser.freq')[1] - 10000.0) < 1e-4)
sf('deesser.amount', 5.0)
check('deesser.amount clamp high 1', abs(get_f(h, 'deesser.amount')[1] - 1.0) < 1e-6)
check('deesser.threshold default -26 dBFS',
      abs(get_f(h, 'deesser.threshold')[1] + 26.0) < 1e-4)
sf('deesser.threshold', -100.0)
check('deesser.threshold clamp low -48', abs(get_f(h, 'deesser.threshold')[1] + 48.0) < 1e-4)
sf('deesser.threshold', 0.0)
check('deesser.threshold clamp high -6', abs(get_f(h, 'deesser.threshold')[1] + 6.0) < 1e-4)
check('deesser.threshold rejects NaN',
      dll.auradsp_set_param(h, b'deesser.threshold', ctypes.byref(f32(float('nan'))), 4) != 0)
check('deesser.threshold rejects Inf',
      dll.auradsp_set_param(h, b'deesser.threshold', ctypes.byref(f32(float('inf'))), 4) != 0)
sf('deesser.threshold', -26.0)
check('deesser.channels 256 rejected',
      dll.auradsp_set_param(h, b'deesser.channels', ctypes.byref(i32(256)), 4) != 0)
check('deesser.channels -1 rejected',
      dll.auradsp_set_param(h, b'deesser.channels', ctypes.byref(i32(-1)), 4) != 0)
check('deesser.channels 0 accepted',
      dll.auradsp_set_param(h, b'deesser.channels', ctypes.byref(i32(0)), 4) == 0 and
      get_i(h, 'deesser.channels') == (0, 0))
check('deesser.channels 255 accepted',
      dll.auradsp_set_param(h, b'deesser.channels', ctypes.byref(i32(255)), 4) == 0 and
      get_i(h, 'deesser.channels') == (0, 255))

# 1) 独立于 gate：gate.enable=0
sf('deesser.freq', 6000.0)
si('gate.enable', 0)
si('deesser.enable', 0)
off_hf = run_sine(h, 8000.0, 0.3)
off_lf = run_sine(h, 500.0, 0.3)  # 2026-12-18（M-10）：关闭态基线，勿与开启态自比
si('deesser.enable', 1)
sf('deesser.amount', 1.0)
on_hf = run_sine(h, 8000.0, 0.3)
on_lf = run_sine(h, 500.0, 0.3)
check('gate off: deesser attenuates HF', on_hf < off_hf * 0.92,
      'on=%.4f off=%.4f' % (on_hf, off_hf))
check('gate off: deesser leaves LF intact',
      abs(on_lf - off_lf) / off_lf < 0.05,
      'on=%.4f off=%.4f' % (on_lf, off_lf))
sf('deesser.threshold', -40.0)
on_hf_low_thr = run_sine(h, 8000.0, 0.3)
check('lower threshold increases reduction',
      on_hf_low_thr < on_hf * 0.90,
      'thr-26=%.4f thr-40=%.4f' % (on_hf, on_hf_low_thr))
sf('deesser.threshold', -26.0)

# 2) gate 打开不应改变 deesser 的衰减量（独立处理，先 deesser 后 gate）
si('gate.enable', 1)
sf('gate.threshold', -60.0)
sf('gate.attack', 1.0)
sf('gate.release', 10.0)
on_hf_gate = run_sine(h, 8000.0, 0.3)
check('gate on: deesser attenuation unchanged', abs(on_hf_gate - on_hf) / on_hf < 0.10,
      'no_gate=%.4f gate=%.4f' % (on_hf, on_hf_gate))

# 3) amount=0 直通
sf('deesser.amount', 0.0)
dry = run_sine(h, 8000.0, 0.3)
check('deesser amount=0 passthrough (+-3%)', abs(dry - off_hf) / off_hf < 0.03,
      'dry=%.4f off=%.4f' % (dry, off_hf))
dll.auradsp_destroy(h)

# 4) 离散 MC 逐声道（不再受 gate.channels 约束）
h, si, sf = make_handle(channels=8)
si('deesser.enable', 1)
sf('deesser.freq', 6000.0)
sf('deesser.amount', 1.0)
mc_on = run_sine(h, 8000.0, 0.3, channels=8, drive_ch=0)
si('deesser.enable', 0)
mc_off = run_sine(h, 8000.0, 0.3, channels=8, drive_ch=0)
check('MC deesser attenuates driven channel', mc_on < mc_off * 0.92,
      'on=%.4f off=%.4f' % (mc_on, mc_off))

# 5) MC 掩码：只处理 ch0；ch1 必须直通；mask=0 全直通
si('deesser.enable', 1)
si('deesser.channels', 0x01)
with_mask = run_sine_all(h, 8000.0, 0.3, 20, channels=8)
si('deesser.channels', 0x00)
no_mask = run_sine_all(h, 8000.0, 0.3, 20, channels=8)
check('MC mask processes selected channel only',
      with_mask[0] < no_mask[0] * 0.92 and
      abs(with_mask[1] - no_mask[1]) / no_mask[1] < 0.03,
      'ch0 on=%.4f off=%.4f ch1 on=%.4f off=%.4f'
      % (with_mask[0], no_mask[0], with_mask[1], no_mask[1]))
check('MC mask=0 passes all channels',
      all(abs(no_mask[c] - 0.3 / math.sqrt(2)) / (0.3 / math.sqrt(2)) < 0.05
          for c in (0, 1)))
dll.auradsp_destroy(h)

def deesser_step_levels():
    """2026-12-18（审查 M-10）：迁移自旧 smoke_gate_deesser 的 2ms 包络阶跃用例。
    128 帧块（≈2.67ms@48k）：前 16 块低幅 8k 正弦建立小包络，之后阶跃到 0.3；
    取阶跃后各块 RMS，验证包络不会瞬间跟随（首块后仍低于稳态）。"""
    hh = dll.auradsp_create(SR, 128)
    assert hh, 'create failed'
    def put_i(pid, value):
        return dll.auradsp_set_param(hh, pid.encode(), ctypes.byref(i32(value)), 4)
    def put_f(pid, value):
        return dll.auradsp_set_param(hh, pid.encode(), ctypes.byref(f32(value)), 4)
    for pid in ('limiter.enable', 'comp.enable', 'eq.enable', 'arbmag.enable',
                'tube.enable', 'crossfeed.enable', 'stereo.enable', 'convolver.enable',
                'ddc.enable', 'liveprog.enable', 'exciter.enable', 'loudness.enable',
                'haas.enable', 'spatial.enable', 'shelf.enable', 'filter.enable',
                'bass.enable', 'bassmono.enable', 'gate.enable'):
        put_i(pid, 0)
    put_i('reverb.preset', -1)
    put_f('post.gain', 0.0)
    put_i('deesser.enable', 1)
    put_f('deesser.freq', 6000.0)
    put_f('deesser.amount', 1.0)
    levels = []
    for block in range(40):
        buf = (ctypes.c_float * (128 * 2))()
        out = (ctypes.c_float * (128 * 2))()
        for i in range(128):
            n = block * 128 + i
            amp = 0.3 if block >= 16 else 0.01
            s = amp * math.sin(2.0 * math.pi * 8000.0 * n / SR)
            buf[i * 2] = s
            buf[i * 2 + 1] = s
        dll.auradsp_process(hh, buf, out, 128)
        if block >= 16:
            levels.append(math.sqrt(sum(out[i * 2] ** 2 for i in range(128)) / 128))
    dll.auradsp_destroy(hh)
    return levels


step_levels = deesser_step_levels()
steady_rms = sum(step_levels[-8:]) / 8.0
check('deesser 2ms envelope follows amplitude step',
      step_levels[1] < steady_rms * 1.08 and steady_rms < 0.18,
      'early=%.4f steady=%.4f' % (step_levels[1], steady_rms))

print()
if FAIL:
    print('DEESSER FAILURES:', FAIL)
    sys.exit(1)
print('deesser: all checks passed')
