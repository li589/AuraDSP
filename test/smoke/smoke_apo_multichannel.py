# -*- coding: utf-8 -*-
# APO 导入多声道脚本引擎实测（APO-IMP-1 S3，2026-12-21）。
#
# 加载 app/auradsp_app/test/fixtures/apo_multichannel_generated.eel——由 Dart
# 生成器（app/auradsp_app/lib/core/liveprog/rbj_biquad_generator.dart）产出，
# 与 test/equalizer_apo_multichannel_test.dart 的同源断言共用同一份夹具
# （生成器改动必须重新生成该夹具，否则本门禁与 Dart 断言会同时失真）。
#
# APO 配置语义：
#   Channel: all → 全部槽 +6 dB；
#   Channel: C  → 中置 -6 dB（6ch/8ch 落 spl2，4ch 无中置）；
#   Channel: RL → 后左 -3 dB（8ch 落 spl6；4ch 落 spl2=BL；6ch 无后环绕）。
# 断言 8ch / 6ch / 4ch 三种布局下各槽相对 spl0 的相对增益。
import ctypes
import math
import os
import sys

_os = os
_sys = sys
_sys.path.insert(0, _os.path.dirname(_os.path.dirname(_os.path.abspath(__file__))))
# C3（2026-12-20）：缺引擎产物 → 整脚本 SKIP(rc=2)
from engine_artifact import require_engine_lib as _elp  # noqa: E402

_ROOT = _os.path.dirname(
    _os.path.dirname(_os.path.dirname(_os.path.abspath(__file__))))
_FIXTURE = _os.path.join(
    _ROOT, 'app', 'auradsp_app', 'test', 'fixtures',
    'apo_multichannel_generated.eel')

if not _os.path.isfile(_FIXTURE):
    # 仓内已提交夹具缺失属仓库损坏，判 FAIL 不 SKIP（RV22-TST-06）
    print('smoke_apo_multichannel: FAIL (fixture missing: %s)' % _FIXTURE)
    sys.exit(1)

dll = ctypes.CDLL(_elp())
dll.auradsp_create.restype = ctypes.c_void_p
dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
dll.auradsp_process.argtypes = [
    ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
    ctypes.POINTER(ctypes.c_float), ctypes.c_int]
dll.auradsp_set_param.restype = ctypes.c_int
dll.auradsp_set_param.argtypes = [
    ctypes.c_void_p, ctypes.c_char_p, ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_get_param.restype = ctypes.c_int
dll.auradsp_get_param.argtypes = [
    ctypes.c_void_p, ctypes.c_char_p, ctypes.c_void_p, ctypes.c_uint32]

h = dll.auradsp_create(48000.0, 480)
assert h
i32 = lambda v: ctypes.c_int32(v)
f32 = lambda v: ctypes.c_float(v)


def set_i(pid, v):
    return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)


def set_str(pid, s):
    b = s.encode('utf-8')
    buf = (ctypes.c_char * len(b)).from_buffer_copy(b)
    return dll.auradsp_set_param(h, pid.encode(), buf, len(b))


def get_i(pid):
    v = ctypes.c_int32()
    rc = dll.auradsp_get_param(h, pid.encode(), ctypes.byref(v), 4)
    assert rc == 0, 'get_param %s rc=%d' % (pid, rc)
    return v.value


N = 480
FREQ = 1000.0
AMP = 0.05


def set_channels(ch):
    assert set_i('channels.count', ch) == 0
    assert set_i('channels.mode', 1) == 0


def load(code):
    assert set_str('liveprogmc.code', code) == 0, 'mc script load failed'
    assert get_i('liveprogmc.status') == 1, 'mc script compile failed'
    assert set_i('liveprogmc.enable', 1) == 0


def measure(ch):
    """注入 1 kHz 正弦，返回 (各声道 RMS, 相对 spl0 的 dB)。"""
    buf = (ctypes.c_float * (N * ch))()
    out = (ctypes.c_float * (N * ch))()
    for n in range(N):
        v = AMP * math.sin(2.0 * math.pi * FREQ * n / 48000.0)
        for c in range(ch):
            buf[n * ch + c] = v
    for _ in range(8):
        dll.auradsp_process(h, buf, out, N)
    rms = []
    for c in range(ch):
        acc = 0.0
        for n in range(N):
            acc += out[n * ch + c] ** 2
        rms.append(math.sqrt(acc / N))
    ref = rms[0]
    assert ref > 1e-9, 'spl0 无信号'
    return rms, [20.0 * math.log10(max(v, 1e-12) / ref) for v in rms]


# all 段 +6 dB 的绝对电平（正弦 RMS = 幅度/√2，再乘 10^(6/20)）。
ALL_GAIN_ABS = (AMP / math.sqrt(2.0)) * (10.0 ** (6.0 / 20.0))


with open(_FIXTURE, 'r', encoding='utf-8') as fh:
    CODE = fh.read()

check_fail = []


def check(cond, why):
    if not cond:
        check_fail.append(why)


# 期望（相对 spl0）：all 段对所有槽同为 +6 dB → 相对差为 0；
# C 段再 -6 dB → 中置槽相对 -6 dB；RL 段再 -3 dB → 后左槽相对 -3 dB。
# 绝对电平另查：all 段必须真的把整体抬了 +6 dB（否则「相对全为 0」会假绿）。

# ---------- 8ch：FL FR C LFE SL SR BL BR ----------
set_channels(8)
load(CODE)
rms8, db8 = measure(8)
print('8ch relative dB:', ' '.join('%.2f' % v for v in db8))
check(
    abs(rms8[0] - ALL_GAIN_ABS) / ALL_GAIN_ABS < 0.05,
    '8ch spl0 绝对电平应体现 all 段 +6 dB（期望 %.5f，实测 %.5f）'
    % (ALL_GAIN_ABS, rms8[0]),
)
for c in (0, 1, 3, 4, 5, 7):
    check(abs(db8[c] - 0.0) < 0.25, '8ch ch%d 应与 spl0 同电平，实测 %.2f' % (c, db8[c]))
check(abs(db8[2] - (-6.0)) < 0.25, '8ch C 槽应比 spl0 低 6 dB，实测 %.2f' % db8[2])
check(abs(db8[6] - (-3.0)) < 0.25, '8ch RL 槽应比 spl0 低 3 dB，实测 %.2f' % db8[6])

# ---------- 6ch：FL FR C LFE SL SR（无后环绕）----------
set_channels(6)
rms6, db6 = measure(6)
print('6ch relative dB:', ' '.join('%.2f' % v for v in db6))
check(
    abs(rms6[0] - ALL_GAIN_ABS) / ALL_GAIN_ABS < 0.05,
    '6ch spl0 绝对电平应体现 all 段 +6 dB（期望 %.5f，实测 %.5f）'
    % (ALL_GAIN_ABS, rms6[0]),
)
for c in (0, 1, 3, 4, 5):
    check(abs(db6[c] - 0.0) < 0.25, '6ch ch%d 应与 spl0 同电平，实测 %.2f' % (c, db6[c]))
check(abs(db6[2] - (-6.0)) < 0.25, '6ch C 槽应比 spl0 低 6 dB，实测 %.2f' % db6[2])

# ---------- 4ch：FL FR BL BR（RL 落 BL=spl2，无中置）----------
set_channels(4)
rms4, db4 = measure(4)
print('4ch relative dB:', ' '.join('%.2f' % v for v in db4))
check(
    abs(rms4[0] - ALL_GAIN_ABS) / ALL_GAIN_ABS < 0.05,
    '4ch spl0 绝对电平应体现 all 段 +6 dB（期望 %.5f，实测 %.5f）'
    % (ALL_GAIN_ABS, rms4[0]),
)
for c in (0, 1, 3):
    check(abs(db4[c] - 0.0) < 0.25, '4ch ch%d 应与 spl0 同电平，实测 %.2f' % (c, db4[c]))
check(abs(db4[2] - (-3.0)) < 0.25, '4ch BL 槽（RL）应比 spl0 低 3 dB，实测 %.2f' % db4[2])

if check_fail:
    for why in check_fail:
        print('FAIL:', why)
    print('smoke_apo_multichannel: FAIL (%d 项)' % len(check_fail))
    sys.exit(1)

print('smoke_apo_multichannel: PASS (8ch/6ch/4ch 槽位映射与 APO 语义一致)')
sys.exit(0)
