#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_mc_comp_gr.py — R-H02：MC 压缩 GR 计量口径契约。

口径（源码事实，钉住防回归）：
  · 引擎 gr.comp 是**所选声道的最大 GR**：comp_process_mc 逐声道/
    逐对处理，vendor 层 jdsp.comp_gr 是块内最大值累加器（每声道
    处理后取 max，块首清零），发布值与 FL/FR 无关；
  · comp.channels 掩码决定哪些声道进累加器：未选声道再响也不
    产生 GR；
  · GR 是块级计量不是锁存：驱动停止后随静音块回到 ~0。

场景：离散 MC 8 声道，只有 ch5（SR）有 ±0.9 噪声、其余声道严格
静音，阈值 -40 dB / 比率 4（GATE-1D 夹具口径，保证真实触发）。
  [A] 掩码全开（逐声道模式）→ gr > 0.5 dB（非 FL/FR 来源）；
  [B] 掩码全开（成对模式）→ gr > 0.5 dB；
  [C] 掩码排除 ch5 → gr == 0（掩码门控成立、无 FL/FR 泄漏）；
  [D] 驱动后接 40 块静音 → gr < 0.1 dB（块级复位、非锁存）。
"""
import ctypes
import os
import random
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
dll.auradsp_get_param.restype = ctypes.c_int
dll.auradsp_get_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]

BLOCK = 512
CH = 8
HOT_CH = 5


def run_case(mode, mask, drive=True, tail_silence=0):
    h = dll.auradsp_create(ctypes.c_float(48000.0), BLOCK)
    assert h, "engine create failed"
    si = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_int32(v)), 4)
    sf = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_float(v)), 4)
    si("channels.count", 8)
    si("channels.mode", 1)
    si("limiter.enable", 0)
    si("comp.enable", 1)
    si("comp.mode", mode)
    si("comp.channels", mask)
    sf("comp.threshold", -40.0)
    sf("comp.ratio", 4.0)
    rng = random.Random(7000 + mode)
    total = BLOCK * CH
    ib = (ctypes.c_float * total)()
    ob = (ctypes.c_float * total)()
    for b in range(30):
        for i in range(BLOCK):
            for c in range(CH):
                ib[i * CH + c] = (rng.uniform(-0.9, 0.9)
                                  if (drive and c == HOT_CH) else 0.0)
        dll.auradsp_process(h, ib, ob, BLOCK)
    for b in range(tail_silence):
        for i in range(total):
            ib[i] = 0.0
        dll.auradsp_process(h, ib, ob, BLOCK)
    gv = ctypes.c_float(0.0)
    rc = dll.auradsp_get_param(h, b"gr.comp", ctypes.byref(gv), 4)
    dll.auradsp_destroy(h)
    assert rc == 0, "get gr.comp rc=%d" % rc
    return gv.value


gr = run_case(mode=0, mask=0xFF)
check("[A] 逐声道模式：仅 SR 有信号 → GR 来自所选声道（> 0.5 dB）",
      gr > 0.5, "gr=%.3f" % gr)

gr = run_case(mode=1, mask=0xFF)
check("[B] 成对模式：仅 SR 有信号 → GR > 0.5 dB", gr > 0.5, "gr=%.3f" % gr)

gr = run_case(mode=0, mask=0xFF & ~(1 << HOT_CH))
check("[C] 掩码排除 SR → GR == 0（无泄漏）", abs(gr) < 0.01, "gr=%.3f" % gr)

gr = run_case(mode=0, mask=0xFF, tail_silence=40)
check("[D] 静音尾巴后 GR 回落 < 0.1 dB（块级计量非锁存）",
      gr < 0.1, "gr=%.3f" % gr)

print("smoke_mc_comp_gr: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
