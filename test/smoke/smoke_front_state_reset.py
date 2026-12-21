"""smoke_front_state_reset.py — 前置效果器 enable/掩码切换的状态清理（F-03）。

验收标准：
  1. psycho（bass.enable）关闭期间换内容，重开首 21 样本不得残留旧干声/过采样器；
     首块应为清零后的 ramp，不是旧音频片段。
  2. shelf 在 gain==0 时仍处理（单位滤波）：0→+12dB 切换首块不出现陈旧状态凹陷。
  3. gate 重开首块直接按当前信号工作（不继承关闭前的包络），RMS 接近稳态。
  4. filter.channels 掩码关→开时节点状态清零，首块瞬态受控（<0.1 绝对峰值）。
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
BL = 128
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
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]


def i32(v):
    return ctypes.c_int32(v)


def f32(v):
    return ctypes.c_float(v)


def make_handle(channels=2):
    h = dll.auradsp_create(SR, BL)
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


def run(h, freq, amp, blocks, channels=2):
    """返回 (块 RMS 列表, 第一块样本列表)。"""
    n0 = 0
    rms = []
    first = None
    for b in range(blocks):
        buf = (ctypes.c_float * (BL * channels))()
        out = (ctypes.c_float * (BL * channels))()
        for i in range(BL):
            s = amp * math.sin(2 * math.pi * freq * (n0 + i) / SR)
            for c in range(channels):
                buf[i * channels + c] = s
        dll.auradsp_process(h, buf, out, BL)
        n0 += BL
        if b == 0:
            first = [out[i * channels] for i in range(BL)]
        rms.append(math.sqrt(sum(out[i * channels] ** 2
                                 for i in range(BL)) / BL))
    return rms, first


# 1) psycho：bass 关闭期间换信号，重开首 21 样本不得残留旧干声
h, si, sf = make_handle()
si('bass.enable', 1)
si('bass.oversample', 1)
sf('bass.harmonics', 0.7)
sf('bass.harmonicblend', 0.7)
sf('bass.subfreq', 25.0)
sf('bass.cutoff', 100.0)
run(h, 100.0, 0.3, 12)
si('bass.enable', 0)
run(h, 200.0, 0.1, 20)               # 状态冻结，干声环仍是 100Hz 旧内容
si('bass.enable', 1)
_, first = run(h, 200.0, 0.3, 1)
blocks, _ = run(h, 200.0, 0.3, 8)
first21 = max(abs(v) for v in first[:21])
check('psycho re-enable clears stale dry ring', first21 < 0.05,
      'first21=%.4f' % first21)
check('psycho re-enable first block does not replay old audio',
      max(abs(v) for v in first) < 0.05,
      'firstBlock=%.4f' % max(abs(v) for v in first))
check('psycho reaches steady after re-enable', blocks[-1] > 0.1,
      'steady=%.4f' % blocks[-1])
dll.auradsp_destroy(h)

# 2) shelf gain==0 恒处理：0→+12 首块不凹陷
h, si, sf = make_handle()
si('shelf.enable', 1)
sf('shelf.freq', 100.0)
sf('shelf.gain', 12.0)
run(h, 25.0, 0.3, 20)
sf('shelf.gain', 0.0)
run(h, 25.0, 0.3, 20)                # 旧实现会整级跳过，状态冻结
sf('shelf.gain', 12.0)
_, first = run(h, 25.0, 0.3, 1)
blocks, _ = run(h, 25.0, 0.3, 8)
check('shelf 0dB keeps processing state', max(abs(v) for v in first) > 0.45 * blocks[-1],
      'first=%.4f steady=%.4f' % (max(abs(v) for v in first), blocks[-1]))
check('shelf 0->+12 has no stale-state overshoot', max(abs(v) for v in first) < 2.0 * blocks[-1],
      'first=%.4f steady=%.4f' % (max(abs(v) for v in first), blocks[-1]))
dll.auradsp_destroy(h)

# 3) gate 重开：首块按当前信号工作
h, si, sf = make_handle()
si('gate.enable', 1)
sf('gate.threshold', -20.0)
sf('gate.attack', 1.0)
sf('gate.release', 10.0)
run(h, 1000.0, 0.3, 10)
si('gate.enable', 0)
run(h, 1000.0, 0.3, 10)
si('gate.enable', 1)
_, first = run(h, 1000.0, 0.3, 1)
blocks, _ = run(h, 1000.0, 0.3, 8)
first_rms = math.sqrt(sum(v * v for v in first) / len(first))
check('gate re-enable starts from current signal', first_rms > 0.8 * blocks[-1],
      'first=%.4f steady=%.4f' % (first_rms, blocks[-1]))
dll.auradsp_destroy(h)

# 4) filter.channels 掩码关→开：状态清零后首块瞬态受控
h, si, sf = make_handle(6)
si('filter.enable', 1)
si('filter.type', 0)
sf('filter.freq', 80.0)
sf('filter.q', 0.707)
si('filter.channels', 0x01)
run(h, 30.0, 0.3, 20, channels=6)
si('filter.channels', 0x00)
run(h, 30.0, 0.3, 10, channels=6)
si('filter.channels', 0x01)
_, first = run(h, 30.0, 0.3, 1, channels=6)
blocks, _ = run(h, 30.0, 0.3, 8, channels=6)
check('filter mask reselect resets stale state', max(abs(v) for v in first) < 0.1,
      'first=%.4f steady=%.4f' % (max(abs(v) for v in first), blocks[-1]))
dll.auradsp_destroy(h)

print()
if FAIL:
    print('FRONT STATE RESET FAILURES:', FAIL)
    sys.exit(1)
print('front_state_reset: all checks passed')
