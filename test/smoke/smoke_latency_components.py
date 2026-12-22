"""smoke_latency_components.py — 引擎分组件延迟 API 与聚合值交叉校验。

2026-12-21（A 路线）：UI 卡片改读 auradsp_get_component_latency_ms，总延迟仍读
auradsp_get_latency_ms。本门禁钉死：
  1. 12 个非零组件之和 == 聚合值（同一 handle/配置/块长）；
  2. 关闭组件返回 0，未知 id 返回 -1；
  3. 已登记零延迟 id 返回 0 且 rc=0。
"""
import ctypes
import os
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.dirname(HERE)
if HERE not in sys.path:
    sys.path.insert(0, HERE)
import engine_artifact as EA  # noqa: E402

DLL = EA.require_engine_lib()  # RV22-TST-04: 缺失整脚本 SKIP
SR = 48000.0
BLOCK = 512
FAIL = []

NONZERO = [
    'bass', 'limiter', 'reverb', 'convolver', 'crossfeed', 'ddc',
    'comp', 'arbmag', 'haas', 'spatial', 'exciter', 'tube',
]
ZERO = [
    'filter', 'deesser', 'gate', 'bassmono', 'shelf', 'dyneq',
    'eq', 'stereo', 'loudness', 'liveprog', 'output',
]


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
dll.auradsp_get_latency_ms.restype = ctypes.c_double
dll.auradsp_get_latency_ms.argtypes = [ctypes.c_void_p]
dll.auradsp_get_component_latency_ms.restype = ctypes.c_int
dll.auradsp_get_component_latency_ms.argtypes = [
    ctypes.c_void_p, ctypes.c_char_p, ctypes.POINTER(ctypes.c_double)]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]


def i32(v):
    return ctypes.c_int32(v)


def f32(v):
    return ctypes.c_float(v)


def set_i(h, pid, v):
    assert dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4) == 0, pid


def set_f(h, pid, v):
    assert dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f32(v)), 4) == 0, pid


def component(h, name):
    out = ctypes.c_double(0)
    rc = dll.auradsp_get_component_latency_ms(h, name.encode(),
                                              ctypes.byref(out))
    return rc, out.value


def make():
    h = dll.auradsp_create(SR, BLOCK)
    assert h
    for pid in ('bass.enable', 'eq.enable', 'tube.enable', 'crossfeed.enable',
                'limiter.enable', 'convolver.enable', 'ddc.enable',
                'liveprog.enable', 'shelf.enable', 'bassmono.enable',
                'haas.enable', 'exciter.enable', 'stereo.enable',
                'arbmag.enable', 'spatial.enable', 'gate.enable',
                'filter.enable', 'dyneq.enable', 'loudness.enable',
                'comp.enable', 'deesser.enable'):
        set_i(h, pid, 0)
    set_i(h, 'reverb.preset', -1)
    set_f(h, 'post.gain', 0.0)
    # 跑一块静音，写入 lat_block_frames=512（comp/arbmag 的真实块长域）。
    buf = (ctypes.c_float * (BLOCK * 2))()
    out = (ctypes.c_float * (BLOCK * 2))()
    dll.auradsp_process(h, buf, out, BLOCK)
    return h


h = make()
# 选一个跨多种延迟模型的配置：comp + reverb + bass + exciter + limiter 前瞻 + haas
set_i(h, 'comp.enable', 1)
set_i(h, 'comp.tfresolution', 1)
set_i(h, 'reverb.preset', 1)
set_i(h, 'bass.enable', 1)
set_f(h, 'bass.gain', 6.0)
set_i(h, 'exciter.enable', 1)
set_f(h, 'exciter.amount', 0.8)
set_i(h, 'limiter.enable', 1)
set_i(h, 'limiter.lookahead', 1)
set_i(h, 'haas.enable', 1)
# RV22-TST-04: 其余 NONZERO 组件逐个启用，不再只验关闭态 0
for _pid in ('crossfeed.enable', 'arbmag.enable', 'spatial.enable',
             'tube.enable', 'convolver.enable', 'ddc.enable'):
    set_i(h, _pid, 1)
set_i(h, 'tube.oversample', 1)   # tube 延迟仅过采样湿声路径产生
set_f(h, 'tube.mix', 0.5)
# tube 延迟仅 mc_independent（多声道独立）路径计，立体声下为 0 属正确语义
_eq = b'GraphicEQ: 20 6.0; 20000 6.0'  # arbmag 需曲线就绪才有延迟
assert dll.auradsp_set_param(h, b'arbmag.string', _eq, len(_eq)) == 0
_buf = (ctypes.c_float * (BLOCK * 2))()
_out = (ctypes.c_float * (BLOCK * 2))()
dll.auradsp_process(h, _buf, _out, BLOCK)
set_f(h, 'haas.delay', 12.0)
set_f(h, 'haas.mix', 1.0)

vals = {}
for name in NONZERO:
    rc, v = component(h, name)
    check('component %s rc=0' % name, rc == 0, 'rc=%d' % rc)
    vals[name] = v
    if name == 'comp':
        check('comp = 74.6667ms (tf1/512)', abs(v - 74.6667) < 0.01,
              'got=%.4f' % v)
    if name == 'limiter':
        check('limiter lookahead = 1.4792ms', abs(v - 1.4792) < 0.01,
              'got=%.4f' % v)
    if name in ('bass', 'reverb', 'exciter', 'crossfeed', 'arbmag',
                'spatial'):
        check('%s enabled latency > 0' % name, v > 0, 'got=%.4f' % v)
    if name == 'haas':
        check('haas = 12ms', abs(v - 12.0) < 0.001, 'got=%.4f' % v)

total = sum(vals.values())
agg = dll.auradsp_get_latency_ms(h)
check('sum(nonzero components) == aggregate',
      abs(total - agg) < 0.01, 'sum=%.4f agg=%.4f' % (total, agg))

# 关掉 comp：该组件必须返 0，聚合值同步下降
set_i(h, 'comp.enable', 0)
rc, v = component(h, 'comp')
check('disabled comp component=0', rc == 0 and v == 0.0, 'rc=%d v=%.4f' % (rc, v))
check('disabled comp aggregate drops by 74.67',
      abs(dll.auradsp_get_latency_ms(h) - (agg - vals['comp'])) < 0.01)

# RV22-TST-04: ZERO 组在启用态复测仍为零（output 无 enable 参数）
for _pid in ('filter.enable', 'deesser.enable', 'gate.enable',
             'bassmono.enable', 'shelf.enable', 'dyneq.enable', 'eq.enable',
             'stereo.enable', 'loudness.enable', 'liveprog.enable'):
    set_i(h, _pid, 1)
_buf = (ctypes.c_float * (BLOCK * 2))()
_out = (ctypes.c_float * (BLOCK * 2))()
dll.auradsp_process(h, _buf, _out, BLOCK)
for name in ZERO:
    rc, v = component(h, name)
    check('known-zero %s rc=0/0ms' % name, rc == 0 and v == 0.0,
          'rc=%d v=%.4f' % (rc, v))

for bad in ('__nope__', ''):
    out = ctypes.c_double(0)
    rc = dll.auradsp_get_component_latency_ms(h, bad.encode(), ctypes.byref(out))
    check('unknown %r rc=-1' % bad, rc == -1, 'rc=%d' % rc)

dll.auradsp_destroy(h)
print()
if FAIL:
    print('LATENCY COMPONENT FAILURES:', FAIL)
    sys.exit(1)
print('latency_components: all checks passed')
