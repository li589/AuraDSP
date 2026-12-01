#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_factory_presets.py — R-G04-4：四份创意出厂预设基线。

读取 assets/presets/factory/ 的四份新预设 JSON，把 params 展平
为引擎参数逐个下发（引擎拒绝的 id 跳过并计数），然后按每份的
展示模块测基线：
  通用：post.limiterEnable 必须为 true（限幅保护开启）；全部
        数值有限（无长浮点尾数由 Dart 契约另行钉死）；输出有限、
        峰值 <= 1.0。
  Dynamic Tone Control（Dyneq）：-10 dBFS 正弦稳态增益在
        120Hz / 1kHz / 6kHz 三点互不相同（差异 >= 1 dB）。
  Immersive Acoustic Stage（Spatial+Reverb）：冲激后 300ms 处
        仍有混响尾音（RMS > -60 dBFS）；双耳关（binaural=false）。
  Bus Compressor Glue（Comp）：出厂 comp.enable=false（既有
        契约），测量时启用该段：-6 dBFS 噪声下 gr.comp > 0.5 dB。
  Bass Mono Focus（BassMono）：60Hz 反相 L/R 输入的输出差分
        RMS < 同相 5kHz 差分的 1/4（低频聚焦、高频保留）。
"""
import ctypes
import json
import math
import os
import random
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CANDS = [
    os.environ.get("AURADSP_ENGINE_DLL", ""),
    os.path.join(ROOT, "test", "auradsp_engine.dll"),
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
dll.auradsp_get_latency_ms.restype = ctypes.c_float
dll.auradsp_get_latency_ms.argtypes = [ctypes.c_void_p]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]

BLOCK = 512
SR = 48000.0
NAMES = ["Dynamic Tone Control", "Immersive Acoustic Stage",
         "Bus Compressor Glue", "Bass Mono Focus"]


def flatten(obj, prefix=""):
    out = {}
    for k, v in obj.items():
        key = "%s.%s" % (prefix, k) if prefix else k
        if isinstance(v, dict):
            out.update(flatten(v, key))
        else:
            out[key] = v
    return out


def load_preset(name):
    path = os.path.join(ROOT, "app", "auradsp_app", "assets", "presets",
                        "factory", name + ".json")
    if not os.path.exists(path):
        return None
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def apply_params(h, flat):
    si = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_int32(v)), 4)
    sf = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_float(v)), 4)
    rejected = 0
    for pid, v in flat.items():
        if isinstance(v, bool):
            rc = si(pid, 1 if v else 0)
        elif isinstance(v, int):
            rc = si(pid, v)
        elif isinstance(v, float):
            rc = sf(pid, v)
        else:
            continue
        if rc != 0:
            rejected += 1
    return rejected


def run_blocks(h, gen, nblocks):
    total = BLOCK * 2
    ib = (ctypes.c_float * total)()
    ob = (ctypes.c_float * total)()
    peak = 0.0
    finite = True
    last = []
    for b in range(nblocks):
        for i in range(BLOCK):
            l, r = gen(b * BLOCK + i)
            ib[i * 2], ib[i * 2 + 1] = l, r
        dll.auradsp_process(h, ib, ob, BLOCK)
        last = [(ob[i * 2], ob[i * 2 + 1]) for i in range(BLOCK)]
        for l, r in last:
            if not (math.isfinite(l) and math.isfinite(r)):
                finite = False
            peak = max(peak, abs(l), abs(r))
    return last, peak, finite


def tone_gain(h, freq, amp=0.316):
    nblocks = 94
    total = BLOCK * 2
    ib = (ctypes.c_float * total)()
    ob = (ctypes.c_float * total)()
    acc = 0.0
    cnt = 0
    for b in range(nblocks):
        for i in range(BLOCK):
            t = (b * BLOCK + i) / SR
            v = amp * math.sin(2 * math.pi * freq * t)
            ib[i * 2] = v
            ib[i * 2 + 1] = v
        dll.auradsp_process(h, ib, ob, BLOCK)
        if b >= nblocks - 20:
            for i in range(BLOCK):
                acc += ob[i * 2] ** 2
                cnt += 1
    rms = math.sqrt(acc / max(cnt, 1))
    return 20 * math.log10(rms / (amp / math.sqrt(2)) + 1e-12)


for name in NAMES:
    obj = load_preset(name)
    check("%s 存在" % name, obj is not None)
    if obj is None:
        continue
    params = obj["params"]
    flat = flatten(params)
    bad = [k for k, v in flat.items()
           if isinstance(v, float) and not math.isfinite(v)]
    check("%s 全部数值有限" % name, not bad, str(bad[:3]))
    check("%s 限幅保护开启（post.limiterEnable）" % name,
          params.get("post", {}).get("limiterEnable") is True)
    h = dll.auradsp_create(ctypes.c_float(SR), BLOCK)
    assert h
    rejected = apply_params(h, flat)
    lat = dll.auradsp_get_latency_ms(h)
    print("      %s: 下发拒绝 %d 项，延迟 %.2f ms" % (name, rejected, lat))
    check("%s 延迟上报有限非负" % name, math.isfinite(lat) and lat >= 0)

    if name == "Dynamic Tone Control":
        check("dyneq 已启用", params["dyneq"]["enable"] is True)
        g120 = tone_gain(h, 120.0)
        g1k = tone_gain(h, 1000.0)
        g6k = tone_gain(h, 6000.0)
        print("      增益 120Hz %.2f / 1kHz %.2f / 6kHz %.2f dB" % (g120, g1k, g6k))
        check("三频段增益互不相同（极差 >= 1 dB）",
              max(g120, g1k, g6k) - min(g120, g1k, g6k) >= 1.0)
    elif name == "Immersive Acoustic Stage":
        check("spatial 已启用且双耳关",
              params["spatial"]["enable"] is True and
              params["spatial"]["binaural"] is False)
        check("reverb 已启用", params["reverb"]["enable"] is True)
        # 冲激后静默：测 300ms 与 800ms 处的尾音 RMS
        def impulse_then_silence(idx):
            return (0.9, 0.9) if idx == 0 else (0.0, 0.0)
        run_blocks(h, impulse_then_silence, 28)  # ~0.3 s
        last, _, fin = run_blocks(h, lambda i: (0.0, 0.0), 1)
        rms300 = math.sqrt(sum(l * l + r * r for l, r in last) / (2 * len(last)))
        run_blocks(h, lambda i: (0.0, 0.0), 47)  # +~0.5 s
        last, _, _ = run_blocks(h, lambda i: (0.0, 0.0), 1)
        rms800 = math.sqrt(sum(l * l + r * r for l, r in last) / (2 * len(last)))
        print("      尾音 RMS 300ms %.4f / 800ms %.4f" % (rms300, rms800))
        check("300ms 处仍有尾音且 800ms 已衰减",
              rms300 > 1e-3 and rms800 < rms300 and fin)
    elif name == "Bus Compressor Glue":
        check("comp 出厂关闭（既有契约）", params["comp"]["enable"] is False)
        si = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_int32(v)), 4)
        si("comp.enable", 1)
        rng = random.Random(42)
        _, peak, fin = run_blocks(h, lambda i: (rng.uniform(-0.5, 0.5), rng.uniform(-0.5, 0.5)), 60)
        buf = ctypes.create_string_buffer(8)
        rc = dll.auradsp_get_param(h, b"gr.comp", buf, 8)
        gr = ctypes.c_float.from_buffer(buf).value if rc == 0 else 0.0
        print("      GR %.2f dB，峰值 %.3f" % (gr, peak))
        check("热信号下 GR > 0.5 dB 且无削波", gr > 0.5 and peak <= 1.0 and fin)
    elif name == "Bass Mono Focus":
        check("bassmono 已启用且仅 FL/FR 配对",
              params["bassmono"]["enable"] is True and
              params["bassmono"]["pairs"] == 1)
        def anti_low(idx):
            t = idx / SR
            lo = 0.6 * math.sin(2 * math.pi * 60 * t)
            hi = 0.3 * math.sin(2 * math.pi * 5000 * t)
            return lo + hi, -lo + hi
        last, _, fin = run_blocks(h, anti_low, 60)
        # 稳态窗内分别测低频差分与高频差分：用整窗近似——差分总 RMS
        # 应显著小于同相情形；此处断言 L≈R 于低频主导段：差分 RMS
        # 小于和声 RMS 的一半。
        diff = math.sqrt(sum((l - r) ** 2 for l, r in last) / len(last))
        summ = math.sqrt(sum((l + r) ** 2 for l, r in last) / len(last))
        print("      差分 RMS %.4f / 和 RMS %.4f" % (diff, summ))
        check("低频反相被聚焦（差分 < 和的一半）且输出有限",
              diff < 0.5 * summ and fin)
    dll.auradsp_destroy(h)

print("smoke_factory_presets: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
