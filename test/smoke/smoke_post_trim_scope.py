#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_post_trim_scope.py — R-H05：post.gain.c2..c7 作用域契约。

事实（源码核实）：逐声道 trim 只在离散多声道链生效
（post_gain_process_mc，mode=1 非双耳时逐声道应用）。矩阵模式
（mode=0）与双耳折叠（mode=1 + spatial.binaural）都改走立体声
链，post 增益只有 vendor 的 c0/c1（apply_post 只写两声道），
其余声道 trim 无效——UI 因此在这两种形态下隐藏 c2..c7 控件
（post_card.dart 以 isStereoPath 判定，与引擎派发一致）。

断言（48k，8 声道）：
  [A] 离散对照：仅 ch5 有正弦，post.gain.c5=+12 dB →
      ch5 稳态 RMS 增益 ≈ +12 dB（trim 真实生效）；
  [B] 矩阵：全声道正弦，c2..c7 全设 +12 dB → 全输出与全 0 时
      逐样本一致（相对差 < 1e-3，trim 完全无效）；
  [C] 双耳：同 [B] 设置 → FL/FR 输出与全 0 时一致，且
      ch2..c7 输出恒为 0（折叠写回口径）。
"""
import ctypes
import math
import os
import sys

# --- engine_artifact：测试二进制路径的唯一解析入口（T1，2026-12-12）---
# 二进制已集中到 test/binaries/<platform>/，禁止再拼 test/ 根字面路径。
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CANDS = [
    os.environ.get("AURADSP_ENGINE_DLL", ""),
    EA.resolve_engine_lib(),
    os.path.join(ROOT, "core", "desktop", "windows", "out", "Release", "auradsp_engine.dll"),
]
CANDS = [p for p in CANDS if p]
DLL = next((p for p in CANDS if os.path.exists(p)), None)
if not DLL:
    print("SKIP（auradsp_engine.dll 不存在）")
    sys.exit(0)

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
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

BLOCK = 512
CH = 8
SR = 48000.0


def run(mode, binaural, trims, hot_channels):
    """trims: dict ch->dB。返回逐声道稳态 RMS 与全输出样本（末块）。"""
    h = dll.auradsp_create(ctypes.c_float(SR), BLOCK)
    assert h, "engine create failed"
    si = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_int32(v)), 4)
    sf = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_float(v)), 4)
    si("channels.count", 8)
    si("channels.mode", mode)
    si("limiter.enable", 0)
    if binaural:
        si("spatial.enable", 1)
        si("spatial.binaural", 1)
    for c, db in trims.items():
        sf("post.gain.c%d" % c, db)
    total = BLOCK * CH
    ib = (ctypes.c_float * total)()
    ob = (ctypes.c_float * total)()
    acc = [0.0] * CH
    cnt = 0
    last = None
    for b in range(60):
        for i in range(BLOCK):
            t = (b * BLOCK + i) / SR
            for c in range(CH):
                ib[i * CH + c] = (0.3 * math.sin(2.0 * math.pi * (300 + 170 * c) * t)
                                  if c in hot_channels else 0.0)
        dll.auradsp_process(h, ib, ob, BLOCK)
        if b >= 50:
            for i in range(BLOCK):
                for c in range(CH):
                    acc[c] += ob[i * CH + c] * ob[i * CH + c]
            cnt += BLOCK
            last = [ob[i] for i in range(total)]
    dll.auradsp_destroy(h)
    rms = [math.sqrt(a / max(cnt, 1)) for a in acc]
    return rms, last


ALL = set(range(8))

# [A] 离散对照：c5 trim 生效
r0, _ = run(1, False, {}, {5})
r1, _ = run(1, False, {5: 12.0}, {5})
gain_db = 20.0 * math.log10(r1[5] / r0[5]) if r0[5] > 0 else -999.0
check("[A] 离散模式 c5=+12dB → ch5 增益 ≈ +12 dB",
      abs(gain_db - 12.0) < 0.6, "got %.2f dB (rms %.4f -> %.4f)" % (gain_db, r0[5], r1[5]))

# [B] 矩阵：c2..c7 全部无效
_, out0 = run(0, False, {}, ALL)
_, out1 = run(0, False, {c: 12.0 for c in range(2, 8)}, ALL)
diff = max(abs(a - b) for a, b in zip(out0, out1))
peak = max(abs(a) for a in out0)
check("[B] 矩阵模式 c2..c7=+12dB → 输出逐样本不变",
      peak > 0.01 and diff < 1e-3 * peak,
      "peak=%.4f diff=%.6f" % (peak, diff))

# [C] 双耳：c2..c7 无效 + 非 FL/FR 输出为零
_, out0 = run(1, True, {}, ALL)
_, out1 = run(1, True, {c: 12.0 for c in range(2, 8)}, ALL)
diff = max(abs(a - b) for a, b in zip(out0, out1))
peak = max(abs(a) for a in out0)
tail = max(abs(out1[i * CH + c]) for i in range(BLOCK) for c in range(2, CH))
check("[C] 双耳模式 c2..c7=+12dB → 输出不变且 ch2..7 恒零",
      peak > 0.01 and diff < 1e-3 * peak and tail == 0.0,
      "peak=%.4f diff=%.6f tail=%.6f" % (peak, diff, tail))

print("smoke_post_trim_scope: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
