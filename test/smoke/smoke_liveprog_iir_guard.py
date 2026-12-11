# -*- coding: utf-8 -*-
"""Liveprog IIRBandSplitter 参数门卫回归（P-074，2026-12-04）。

背景：脚本页「三频段 Linkwitz-Riley 分频」模板旧版漏传 srate
（IIRBandSplitterInit(sp_mem, 250, 3500)），且 Process 只传 2 个参数；
两个内建都是 varparm，Process 会向 parms[2..] 写回频段输出，参数不足时
写的是调用方数组之外的野指针 —— auradsp_engine.dll 0xC0000005，整机闪退，
且坏脚本随 session_state 持久化，之后每次启动必崩。

本测试在独立子进程中逐个用例加载引擎（崩溃不会带走父进程），钉住：
- 旧坏模板：不崩、输出有限且为静音；
- 修正模板：不崩、稳态峰值 ≈ 0.5（分频器零增益直通）；
- Process 缺输出参数：不崩，spl0 原样直通（0.5）；
- Init 采样率非法 / 分频点越界：不崩、退化为静音。

用法：python test/smoke/smoke_liveprog_iir_guard.py（退出码 0 = 全绿）
"""
import ctypes
import math
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "test"))
from engine_artifact import find_engine_lib  # noqa: E402

DLL = os.environ.get("AURADSP_ENGINE_DLL") or find_engine_lib(platform="windows")
SR, N, BLOCKS = 48000.0, 512, 12

# 旧版 buggy 模板原文（P-074 修复前的 eel_templates.dart splitter）。
BROKEN_TEMPLATE = """/*
 * AuraDSP EEL2: 3-Band Linkwitz-Riley Splitter
 */
slider1:0<-12,12,0.5>Low Gain (dB)
slider2:0<-12,12,0.5>Mid Gain (dB)
slider3:0<-12,12,0.5>High Gain (dB)

@init
sp_mem = 0;
IIRBandSplitterInit(sp_mem, 250, 3500);

@slider
g_low = 10 ^ (slider1 / 20);
g_mid = 10 ^ (slider2 / 20);
g_hi  = 10 ^ (slider3 / 20);

@sample
IIRBandSplitterProcess(sp_mem, spl0);
low = sp_mem[0];
mid = sp_mem[1];
hi  = sp_mem[2];

spl0 = low * g_low + mid * g_mid + hi * g_hi;
spl1 = spl0;
"""

# 修正后的模板（与 eel_templates.dart 同步）：Init 4 参 = 三频段，Process 5 参。
FIXED_TEMPLATE = """/*
 * AuraDSP EEL2: 3-Band Linkwitz-Riley Splitter
 */
slider1:0<-12,12,0.5>Low Gain (dB)
slider2:0<-12,12,0.5>Mid Gain (dB)
slider3:0<-12,12,0.5>High Gain (dB)

@init
sp_mem = 0;
IIRBandSplitterInit(sp_mem, srate, 250, 3500);

@slider
g_low = 10 ^ (slider1 / 20);
g_mid = 10 ^ (slider2 / 20);
g_hi  = 10 ^ (slider3 / 20);

@sample
IIRBandSplitterProcess(sp_mem, spl0, low, mid, high);

spl0 = low * g_low + mid * g_mid + high * g_hi;
spl1 = spl0;
"""

# Process 只传 mem/in：P-074 之前这里越界写 parms[2..3] 直接崩溃。
MISSING_OUTPUTS = """@init
sp_mem = 0;
IIRBandSplitterInit(sp_mem, srate, 250, 3500);
@sample
IIRBandSplitterProcess(sp_mem, spl0);
spl1 = spl0;
"""

# Init 的 srate 位置被填了 250（旧模板形态），分频点 3500 越过 fs/2 → 拒绝。
BAD_SRATE = """@init
sp_mem = 0;
IIRBandSplitterInit(sp_mem, 250, 3500);
@sample
IIRBandSplitterProcess(sp_mem, spl0, low, mid, high);
spl0 = low + mid + high;
spl1 = spl0;
"""

# 合法 srate 但分频点 30kHz 越过 Nyquist → 拒绝，避免 tan() 翻转出直流增益。
BAD_CROSSOVER = """@init
sp_mem = 0;
IIRBandSplitterInit(sp_mem, srate, 250, 30000);
@sample
IIRBandSplitterProcess(sp_mem, spl0, low, mid, high);
spl0 = low + mid + high;
spl1 = spl0;
"""

# ---- P-075（五域 T11/T12/T13）新增：跨度/索引/伪造 bands 守卫 ----
# 偏移靠近 2^24 池尾，结构体整段跨出池外 → Init 必须在写 gmem 前拒绝。
INIT_OFFSET_NEAR_POOL_END = """@init
sp_mem = 16777200;
IIRBandSplitterInit(sp_mem, srate, 250, 3500);
@sample
IIRBandSplitterProcess(sp_mem, spl0, low, mid, high);
spl0 = low + mid + high;
spl1 = spl0;
"""

# 偏移非有限（脚本可算出 Inf/NaN）：转换前必须拒绝。
INIT_OFFSET_NOT_FINITE = """@init
sp_mem = 1e30;
IIRBandSplitterInit(sp_mem, srate, 250, 3500);
@sample
IIRBandSplitterProcess(sp_mem, spl0, low, mid, high);
spl0 = low + mid + high;
spl1 = spl0;
"""

# 脚本伪造 gmem[0]（bands 数值由 gmem 决定）：2 频段结构体按 8 频段解引用
# 且基址靠近池尾 → Process/ClearState 必须拒绝而不是越界读写。
FORGED_BANDS_NEAR_POOL_END = """@init
sp_mem = 16777100;
IIRBandSplitterInit(sp_mem, srate, 250);
sp_mem[0] = 8;
@sample
IIRBandSplitterProcess(sp_mem, spl0, low, mid, high);
spl0 = low + mid + high;
spl1 = spl0;
"""

# FFTConv1d：IR 指针靠近池尾且 irLen 超出剩余跨度 → Init 拒绝。
FFTCONV_IR_NEAR_POOL_END = """@init
c = Conv1DInit(0, 4096, 16776000);
@sample
spl1 = spl0;
"""

# FFTConv1d：Process 的 idx 越界（region 表外）→ 拒绝，不得把野指针
# 当卷积器对象使用。
FFTCONV_PROCESS_BAD_IDX = """@init
x_mem = 0;
c = Conv1DInit(0, 64, 64);
@sample
Conv1DProcess(999999, x_mem);
spl1 = spl0;
"""

CASES = [
    {"name": "broken_template_no_crash", "script": BROKEN_TEMPLATE,
     "expect_silence": True},
    {"name": "fixed_template_passthrough", "script": FIXED_TEMPLATE,
     "expect_peak": 0.5},
    {"name": "process_missing_outputs", "script": MISSING_OUTPUTS,
     "expect_peak": 0.5},
    {"name": "init_bad_sample_rate", "script": BAD_SRATE,
     "expect_silence": True},
    {"name": "init_crossover_over_nyquist", "script": BAD_CROSSOVER,
     "expect_silence": True},
    {"name": "init_offset_near_pool_end", "script": INIT_OFFSET_NEAR_POOL_END,
     "expect_silence": True},
    {"name": "init_offset_not_finite", "script": INIT_OFFSET_NOT_FINITE,
     "expect_silence": True},
    {"name": "forged_bands_near_pool_end", "script": FORGED_BANDS_NEAR_POOL_END,
     "expect_silence": True},
    {"name": "fftconv_ir_near_pool_end", "script": FFTCONV_IR_NEAR_POOL_END,
     "expect_peak": 0.5},
    {"name": "fftconv_process_bad_idx", "script": FFTCONV_PROCESS_BAD_IDX,
     "expect_peak": 0.5},
]


def run_case(case):
    name = case["name"]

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

    def set_i(handle, pid, value):
        return dll.auradsp_set_param(handle, pid.encode(),
                                     ctypes.byref(ctypes.c_int32(value)), 4)

    def set_str(handle, pid, value):
        raw = value.encode("utf-8")
        return dll.auradsp_set_param(handle, pid.encode(),
                                     (ctypes.c_char * len(raw)).from_buffer_copy(raw),
                                     len(raw))

    def get_i(handle, pid):
        value = ctypes.c_int32()
        rc = dll.auradsp_get_param(handle, pid.encode(), ctypes.byref(value), 4)
        if rc != 0:
            raise AssertionError(f"get_param {pid!r} rc={rc}")  # TST1-28
        return value.value

    handle = dll.auradsp_create(SR, N)
    if not handle:
        print("FAIL  %s: auradsp_create returned NULL" % name)
        return 1
    try:
        set_i(handle, "limiter.enable", 0)
        if set_str(handle, "liveprog.code", case["script"]) != 0:
            print("FAIL  %s: liveprog.code rejected" % name)
            return 1
        if get_i(handle, "liveprog.status") != 1:
            print("FAIL  %s: compile status != 1" % name)
            return 1
        if set_i(handle, "liveprog.enable", 1) != 0:
            print("FAIL  %s: liveprog.enable rejected" % name)
            return 1

        total = N * 2
        peak = 0.0
        peak_all = 0.0
        for block in range(BLOCKS):
            buf = (ctypes.c_float * total)()
            for i in range(N):
                sample = 0.5 * math.sin(2 * math.pi * 440.0 * (block * N + i) / SR)
                buf[i * 2] = sample
                buf[i * 2 + 1] = sample
            out = (ctypes.c_float * total)()
            dll.auradsp_process(handle, buf, out, N)  # 崩溃点：应安全返回
            if not all(math.isfinite(out[i]) for i in range(total)):
                print("FAIL  %s: non-finite audio output" % name)
                return 1
            # 静音判定看全程（TST1-40）：只看尾 4 块会漏掉前段爆音。
            # peak 字段分开记：expect_peak 用稳态尾段，silence 用全程。
            block_peak = max(abs(out[i]) for i in range(total))
            peak_all = max(peak_all, block_peak)
            if block >= BLOCKS - 4:
                peak = max(peak, block_peak)

        if case.get("expect_peak") is not None:
            if not math.isclose(peak, case["expect_peak"], rel_tol=0.0, abs_tol=0.02):
                print("FAIL  %s: peak=%r want≈%r" %
                      (name, peak, case["expect_peak"]))
                return 1
        if case.get("expect_silence") and peak_all > 1e-6:
            print("FAIL  %s: expected silence (all blocks), peak=%r" % (name, peak_all))
            return 1
        print("PASS  %s" % name)
        return 0
    finally:
        dll.auradsp_destroy(handle)


def main():
    if len(sys.argv) == 4 and sys.argv[1] == "--run-case":
        index = int(sys.argv[3])
        if index < 0 or index >= len(CASES) or sys.argv[2] != CASES[index]["name"]:
            print("FAIL  invalid case selector")
            return 2
        return run_case(CASES[index])
    if len(sys.argv) != 1:
        print("usage: %s" % os.path.basename(__file__))
        return 2
    # 模板对账（TST1-40）：FIXED_TEMPLATE 必须与产品模板逐行一致
    # （产品多两行注释，归一化去掉纯注释行后比对），产品模板退化此门变红。
    tpl_path = os.path.join(ROOT, "app", "auradsp_app", "lib", "core",
                            "liveprog", "eel_templates.dart")
    failures = []
    try:
        dart = open(tpl_path, encoding="utf-8").read()
    except OSError as exc:
        print("FAIL  产品模板不可读：%s" % exc)
        return 1
    import re as _re
    m = _re.search(r"id: 'splitter'.*?code: '''(.*?)'''", dart, _re.S)
    if not m:
        print("FAIL  产品模板 splitter 条目未找到")
        return 1

    def _norm(t):
        out = []
        for ln in t.strip().splitlines():
            code = ln.split("//")[0].rstrip()
            if code.strip():
                out.append(code)
        return out
    if _norm(m.group(1)) != _norm(FIXED_TEMPLATE):
        print("FAIL  FIXED_TEMPLATE 与产品模板不一致")
        print("  产品: %r" % _norm(m.group(1)))
        print("  本门: %r" % _norm(FIXED_TEMPLATE))
        return 1
    print("PASS  FIXED_TEMPLATE 与产品模板对账一致")
    # 变异自检：产品模板退回旧形态（Init 漏 srate）必须被对账抓住。
    mutated = m.group(1).replace("IIRBandSplitterInit(sp_mem, srate, 250, 3500)",
                                 "IIRBandSplitterInit(sp_mem, 250, 3500)")
    if _norm(mutated) == _norm(FIXED_TEMPLATE):
        print("FAIL  反向自检：模板变异未被对账抓住")
        return 1
    print("PASS  反向自检：模板退回旧形态被对账抓住")
    if not DLL or not os.path.isfile(DLL):
        print("SKIP（auradsp_engine.dll 不存在：%s）" % DLL)
        return 0

    env = os.environ.copy()
    env["PYTHONIOENCODING"] = "utf-8"
    for index, case in enumerate(CASES):
        name = case["name"]
        try:
            result = subprocess.run(
                [sys.executable, os.path.abspath(__file__), "--run-case", name, str(index)],
                cwd=ROOT, env={**env, "PYTHONIOENCODING": "utf-8"}, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=60,
                check=False)
            output = (result.stdout or "") + (result.stderr or "")
            if result.returncode == 0:
                print("PASS  %s" % name)
            else:
                failures.append(name)
                print("FAIL  %s: rc=%d" % (name, result.returncode))
                if output.strip():
                    print(output[:3000].rstrip())
        except subprocess.TimeoutExpired:
            failures.append(name)
            print("FAIL  %s: timeout after 60s" % name)

    print("=" * 46)
    if failures:
        print("FAILURES: %s" % failures)
        return 1
    print("ALL PASS：IIRBandSplitter varparm 参数门卫")
    return 0


if __name__ == "__main__":
    sys.exit(main())
