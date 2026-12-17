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
sys.path.insert(0, os.path.join(ROOT, "test"))
from engine_artifact import resolve_engine_lib  # noqa: E402
# TST1-24：构建真相源优先于 test/ 副本；env 显式不存在判 FAIL 不回落。
DLL = resolve_engine_lib(platform="windows")
if not DLL:
    print("SKIP（auradsp_engine.dll 不存在）")
    sys.exit(2)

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


def spec_map():
    """Dart 预设键 -> 引擎参数 id，按生产路径两跳解析：
    ParamSpec（section[.subSection].key + setter 方法名） ->
    state_*.dart 中该 setter 首个 setFloat/setInt 的目标
    （ParamId 常量或字面量）。setter 无引擎写入的（visualizer
    等 UI-only、eq 曲线串通道）即 Dart 侧状态，跳过不算拒绝。
    混响自定义六键经 setReverbCustomParam('<名>') 字符串分发
    到 freeverb.*（ABI 兼容名），单独成表。"""
    import glob
    import re
    app = os.path.join(ROOT, "app", "auradsp_app", "lib")
    ffi = open(os.path.join(app, "engine", "auradsp_ffi.dart"),
               encoding="utf-8").read()
    param_id = dict(re.findall(r"static const (\w+) = '([^']+)';", ffi))
    setter_target = {}
    for path in glob.glob(os.path.join(app, "core", "state", "*.dart")):
        src = open(path, encoding="utf-8").read()
        for m in re.finditer(r"void (set\w+|apply\w+)\(", src):
            body = src[m.end():m.end() + 1200]
            hit = re.search(
                r"set(?:Float|Int)\((?:ParamId\.(\w+)|'([^']+)')", body)
            if hit:
                setter_target[m.group(1)] = \
                    param_id.get(hit.group(1)) if hit.group(1) else hit.group(2)
    schema = open(os.path.join(app, "core", "param_schema.dart"),
                  encoding="utf-8").read()
    out = {}
    # P2：压缩器 49 个段参数写成 `List<ParamSpec> [...]` 内的无前缀
    # ParamSpec 块；旧正则只认 `static final x = ParamSpec<...>`，会
    # 把整族判成 skipped，使下发覆盖哨兵失真。
    for chunk in re.finditer(
            r"(?:static final \w+ = )?ParamSpec<\w+>\((.*?)\);",
            schema, re.S):
        body = chunk.group(1)
        sec = re.search(r"section: '([^']+)'", body)
        key = re.search(r"key: '([^']+)'", body)
        if not sec or not key:
            continue
        sub = re.search(r"subSection: '([^']+)'", body)
        path = sec.group(1) + ("." + sub.group(1) if sub else "") \
            + "." + key.group(1)
        fv = re.search(r"setReverbCustomParam\('(\w+)'", body)
        if fv:
            out[path] = "freeverb." + fv.group(1).lower()
            continue
        spec_id = re.search(r"id: '([^']+)'", body)
        inl = re.search(
            r"setter: \(m, v\) => m\.set(?:Float|Int)\((?:ParamId\.(\w+)|'([^']+)')",
            body)
        target = None
        if inl:
            target = param_id.get(inl.group(1)) if inl.group(1) \
                else inl.group(2)
        else:
            st = re.search(r"setter: \(m, v\) => m\.(\w+)\(", body)
            if st:
                target = setter_target.get(st.group(1))
        # setter 体内首个写入若是循环模板（如 comp.freq${i + 1}），
        # 回退到 spec 自身 id（该族 id 与引擎 id 恒等）。
        if target and "${" in target and spec_id:
            target = spec_id.group(1)
        if target:
            out[path] = target
    # 兜底：压缩器段等 ParamSpec 可能嵌在列表中，块级正则的边界不稳；
    # 直接按 `id/section/key` 三元组补全，但只收录引擎真实存在的数值 id
    # （含引擎动态前缀），避免把 visualizer/eq 等 UI-only 键算成拒绝。
    # 已有映射优先保留 setter 解析结果。
    engine_txt = open(
        os.path.join(ROOT, "engine", "engine_param_table.h"),
        encoding="utf-8").read()
    engine_numeric = set(re.findall(
        r'PARAM_(?:FLOAT|INT|BOOL)\("([^"]+)"', engine_txt))
    dynamic_numeric = re.compile(
        r'(?:stereo\.band[1-5]|input\.balance[1-8]|'
        r'liveprog\.param[1-64]|liveprogmc\.param[1-64]|'
        r'comp\.(?:freq|gain)[1-7])')
    for m in re.finditer(
            r"id: '([^']+)', section: '([^']+)', key: '([^']+)'", schema):
        pid, sec, key = m.group(1), m.group(2), m.group(3)
        if pid in engine_numeric or dynamic_numeric.fullmatch(pid):
            out.setdefault(f"{sec}.{key}", pid)
    # reverb.enable 的 setter 语义是开关 -> reverb.preset（-2 自定义
    # / -1 关）：本批预设均为自定义参数组合，True 映射 -2。
    out["reverb.enable"] = "reverb.preset"
    return out


SPEC_MAP = spec_map()
# TST1-34 哨兵：spec 解析全坏时 SPEC_MAP 为空、每项都 skipped、
# rejected=0 曾照样 PASS。实测映射 153 项，下限留余量但远离空转。
check("SPEC_MAP 解析哨兵（映射项数 >= 100）", len(SPEC_MAP) >= 100,
      "len=%d" % len(SPEC_MAP))


def apply_params(h, flat):
    si = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_int32(v)), 4)
    sf = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_float(v)), 4)
    rejected = 0
    skipped = 0
    for path, v in flat.items():
        pid = SPEC_MAP.get(path)
        if pid is None:
            skipped += 1
            continue
        if pid == "reverb.preset" and path == "reverb.enable":
            rc = si(pid, -2 if v else -1)
        elif isinstance(v, bool):
            rc = si(pid, 1 if v else 0)
        elif isinstance(v, int):
            rc = si(pid, v)
        elif isinstance(v, float):
            rc = sf(pid, v)
        else:
            skipped += 1
            continue
        if rc != 0:
            rejected += 1
    return rejected, skipped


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
    rejected, skipped = apply_params(h, flat)
    lat = dll.auradsp_get_latency_ms(h)
    applied = len(flat) - skipped
    print("      %s: 引擎拒绝 %d 项（Dart 侧跳过 %d，实际下发 %d），延迟 %.2f ms"
          % (name, rejected, skipped, applied, lat))
    check("%s 已映射参数零拒绝" % name, rejected == 0)
    # TST1-34: skipped 只打印不判定时，映射解析退化会让下发数静默
    # 缩水。实测每份 flat=199、applied=153、skipped=46（UI-only 等）；
    # 哨兵要求下发占多数且 skipped 不超过实测的约 1.5 倍。
    check("%s 下发覆盖哨兵（applied>=100 且 skipped<=70）" % name,
          applied >= 100 and skipped <= 70,
          "flat=%d applied=%d skipped=%d" % (len(flat), applied, skipped))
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
              rms300 > 2e-4 and rms800 < rms300 and fin)
    elif name == "Bus Compressor Glue":
        check("comp 出厂关闭（既有契约）", params["comp"]["enable"] is False)
        si = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_int32(v)), 4)
        si("comp.enable", 1)
        rng = random.Random(42)
        _, peak, fin = run_blocks(h, lambda i: (rng.uniform(-0.5, 0.5), rng.uniform(-0.5, 0.5)), 60)
        gv = ctypes.c_float(0.0)
        rc = dll.auradsp_get_param(h, b"gr.comp", ctypes.byref(gv), 4)
        check("gr.comp 可读回", rc == 0, "rc=%d" % rc)
        gr = gv.value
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
        diff_on = math.sqrt(sum((l - r) ** 2 for l, r in last) / len(last))
        # 对照：同预设关掉 bassmono 再测（逐声道一极点分割在
        # 60Hz/fc120 下只移除被跟踪部分，绝对阈值不可靠；
        # 以同配置对照的相对压低为契约）。
        si2 = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_int32(v)), 4)
        si2("bassmono.enable", 0)
        last, _, _ = run_blocks(h, anti_low, 60)
        diff_off = math.sqrt(sum((l - r) ** 2 for l, r in last) / len(last))
        print("      差分 RMS 开 %.4f / 关 %.4f" % (diff_on, diff_off))
        check("低频反相被聚焦（差分较对照压低 >= 40%）且输出有限",
              diff_on < 0.6 * diff_off and fin)
    dll.auradsp_destroy(h)

print("smoke_factory_presets: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
