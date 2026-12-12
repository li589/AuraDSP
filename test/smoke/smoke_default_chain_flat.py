# -*- coding: utf-8 -*-
"""smoke_default_chain_flat.py - the default 2ch chain must be flat when every
effect is switched off (owner ruling 2026-12-11).

Ruling: "the engine default 2ch chain should be flat (when nothing is enabled
in the UI - the limiter has a switch too - and no plugin/script is loaded)".

What "flat" means here: with every effect stage disabled the chain must not
change the signal at all - unity gain and no colouring across the band. The
off set is derived from the engine parameter table itself (every "*.enable"
id), so a newly added effect is covered automatically instead of drifting
into this gate as an unlisted exception.

Method: a private engine instance (no shared parameter block, so this gate
cannot pollute other smokes the way the shared block did during the
2026-12-11 caliber experiments). Sines at 100 Hz / 1 kHz / 5 kHz are pushed
through auradsp_process and the steady-state RMS plus the peak are compared
against the injected level.

Reverse self-check: enabling the bass stage must break the flatness
assertion - otherwise the gate would be vacuous.
"""
import ctypes
import math
import os
import re
import sys

# --- engine_artifact：引擎产物路径的唯一解析入口（P2，2026-12-12）---
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DLL = EA.resolve_engine_lib()
PARAM_TABLE = os.path.join(ROOT, 'engine', 'engine_param_table.h')

SR = 48000.0
BLOCK = 512
AMP = 0.2
TOL = 0.01  # +-1% unity

FAIL = []


def check(name, cond, detail=''):
    print(('PASS  ' if cond else 'FAIL  ') + name +
          ('  ' + detail if detail and not cond else ''))
    if not cond:
        FAIL.append(name)


# ---- derive the off set from the engine parameter table --------------------
table = open(PARAM_TABLE, encoding='utf-8').read()
ENABLE_IDS = sorted(set(re.findall(r'"([a-z][a-z0-9.]*\.enable)"', table)))

check('engine parameter table exposes effect enable ids',
      len(ENABLE_IDS) >= 20, 'count=%d' % len(ENABLE_IDS))
check('the limiter switch is part of the off set (owner ruling)',
      'limiter.enable' in ENABLE_IDS)
check('the script/plugin carriers are part of the off set',
      all(i in ENABLE_IDS for i in ('liveprog.enable', 'arbmag.enable',
                                    'convolver.enable', 'ddc.enable')))

dll = ctypes.CDLL(DLL)
dll.auradsp_create.restype = ctypes.c_void_p
dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
dll.auradsp_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
                                ctypes.POINTER(ctypes.c_float), ctypes.c_int]
dll.auradsp_set_param.restype = ctypes.c_int
dll.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]

h = dll.auradsp_create(SR, BLOCK)
assert h, 'engine create failed'


def set_i(pid, v):
    return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(ctypes.c_int32(v)), 4)


def set_f(pid, v):
    return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(ctypes.c_float(v)), 4)


def measure(freq, amp=AMP, blocks=40):
    """returns ((rms_l, peak_l), (rms_r, peak_r)) of the steady state tail.

    TST1-18: the two channels are driven at different levels (L=amp,
    R=amp/2) and measured separately, so a silent/gain-shifted/swapped
    right channel cannot hide behind a flat left channel.

    The settle window matters: the chain applies a first order DC blocker
    (corner about 8 Hz), so a short window still measures its settling
    transient and reports a low band deficit that is not real coloration
    (measured 2026-12-11: 16 blocks reported -1.25% at 100 Hz, 40 blocks
    report +0.04%).
    """
    n0 = 0
    rms = [0.0, 0.0]
    peak = [0.0, 0.0]
    for b in range(blocks):
        buf = (ctypes.c_float * (BLOCK * 2))()
        for i in range(BLOCK):
            s = amp * math.sin(2.0 * math.pi * freq * (n0 + i) / SR)
            buf[i * 2] = s
            buf[i * 2 + 1] = 0.5 * s
        out = (ctypes.c_float * (BLOCK * 2))()
        dll.auradsp_process(h, buf, out, BLOCK)
        n0 += BLOCK
        if b >= blocks - 8:
            for ch in (0, 1):
                acc = sum(out[i * 2 + ch] ** 2 for i in range(BLOCK)) / BLOCK
                rms[ch] += math.sqrt(acc)
                peak[ch] = max(peak[ch],
                               max(abs(out[i * 2 + ch]) for i in range(BLOCK)))
    return (rms[0] / 8.0, peak[0]), (rms[1] / 8.0, peak[1])


# ---- switch every effect stage off -----------------------------------------
failed_set = []
for pid in ENABLE_IDS:
    if set_i(pid, 0) != 0:
        failed_set.append(pid)
check('every effect stage can be switched off through the public param API',
      not failed_set, 'failed=%s' % failed_set)

expect_rms = AMP / math.sqrt(2.0)
for freq in (100.0, 1000.0, 5000.0, 10000.0):
    (rms_l, peak_l), (rms_r, peak_r) = measure(freq)
    print('       %6d Hz  L rms_ratio=%.4f peak_ratio=%.4f'
          '  R rms_ratio=%.4f peak_ratio=%.4f' %
          (int(freq), rms_l / expect_rms, peak_l / AMP,
           rms_r / (0.5 * expect_rms), peak_r / (0.5 * AMP)))
    for ch, rms, peak, scale in (('L', rms_l, peak_l, 1.0),
                                 ('R', rms_r, peak_r, 0.5)):
        check('chain is flat at %d Hz %s (RMS unity, +-1%%)' % (int(freq), ch),
              abs(rms - scale * expect_rms) / (scale * expect_rms) < TOL,
              'rms=%.6f expect=%.6f' % (rms, scale * expect_rms))
        check('chain is flat at %d Hz %s (peak unity, +-1%%)' % (int(freq), ch),
              abs(peak - scale * AMP) / (scale * AMP) < TOL,
              'peak=%.6f expect=%.6f' % (peak, scale * AMP))
    check('channels keep their own level at %d Hz (no swap/fold)' % int(freq),
          abs(rms_r / rms_l - 0.5) < TOL,
          'rms_l=%.6f rms_r=%.6f' % (rms_l, rms_r))

# ---- reverse self-check: the flatness assertion must be able to fail ------
set_i('bass.enable', 1)
set_f('bass.gain', 10.0)
(rms_on, _), (rms_on_r, _) = measure(100.0)
check('reverse self-check: enabling bass breaks flatness (gate is not vacuous)',
      abs(rms_on - expect_rms) / expect_rms > TOL and
      abs(rms_on_r - 0.5 * expect_rms) / (0.5 * expect_rms) > TOL,
      'rms_l=%.6f rms_r=%.6f expect=%.6f' % (rms_on, rms_on_r, expect_rms))

dll.auradsp_destroy(h)

print('RESULT: ' + ('PASS' if not FAIL else 'FAIL (%d)' % len(FAIL)))
sys.exit(0 if not FAIL else 1)
