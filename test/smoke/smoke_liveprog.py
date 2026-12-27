# -*- coding: utf-8 -*-
# M2 Liveprog 引擎级验证：代码加载/编译错误/滑块/使能旁路/卸载/回读
import ctypes, math

# S1 迁移（2026-11-01）：路径统一走 test/engine_artifact 解析
import os as _os, sys as _sys
_sys.path.insert(0, _os.path.dirname(_os.path.dirname(_os.path.abspath(__file__))))
# C3（2026-12-20）：缺引擎产物 → 整脚本 SKIP(rc=2)
from engine_artifact import require_engine_lib as _elp, REPO_ROOT as _RR  # noqa: E402
dll = ctypes.CDLL(_elp())
dll.auradsp_create.restype = ctypes.c_void_p
dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
dll.auradsp_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float), ctypes.POINTER(ctypes.c_float), ctypes.c_int]
dll.auradsp_set_param.restype = ctypes.c_int
dll.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_get_param.restype = ctypes.c_int
dll.auradsp_get_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_last_error.restype = ctypes.c_char_p
dll.auradsp_last_error.argtypes = [ctypes.c_void_p]

h = dll.auradsp_create(48000.0, 480)
i32 = lambda v: ctypes.c_int32(v)
f32 = lambda v: ctypes.c_float(v)

def set_i(pid, v): return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)
def set_f(pid, v): return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f32(v)), 4)
def set_str(pid, s):
    b = s.encode("utf-8")
    buf = (ctypes.c_char * len(b)).from_buffer_copy(b)
    return dll.auradsp_set_param(h, pid.encode(), buf, len(b))
def get_i(pid):
    v = ctypes.c_int32()
    rc = dll.auradsp_get_param(h, pid.encode(), ctypes.byref(v), 4)
    if rc != 0:
        raise AssertionError(f"get_param {pid!r} rc={rc}")  # TST1-28
    return v.value
def get_f(pid):
    v = ctypes.c_float()
    rc = dll.auradsp_get_param(h, pid.encode(), ctypes.byref(v), 4)
    if rc != 0:
        raise AssertionError(f"get_param {pid!r} rc={rc}")  # TST1-28
    return v.value
def get_str(pid, n=4096):
    buf = ctypes.create_string_buffer(n)
    rc = dll.auradsp_get_param(h, pid.encode(), buf, n)
    return rc, buf.value.decode("utf-8", "replace")

N = 480
buf = (ctypes.c_float * (N*2))()
out = (ctypes.c_float * (N*2))()

def peak():
    return max(abs(out[i]) for i in range(N*2))

def run_blocks(k=30):
    ph = 0.0
    for _ in range(k):
        for n in range(N):
            s = 0.3 * math.sin(ph)
            ph += 2*math.pi*220.0/48000.0
            buf[2*n] = s; buf[2*n+1] = s
        dll.auradsp_process(h, buf, out, N)

script = """/* 增益 × slider1（实时读值） */
@init
dbg = 1;
@sample
spl0 *= slider1;
spl1 *= slider1;
"""

# 1) 正常脚本加载
rc = set_str("liveprog.code", script)
st = get_i("liveprog.status")
print("1) code rc=%d status=%d err=%s" % (rc, st, dll.auradsp_last_error(h).decode()))
assert rc == 0 and st == 1

# 2) 滑块增益 2.0 + 使能 → 输出翻倍
assert set_f("liveprog.param1", 2.0) == 0
assert set_i("liveprog.enable", 1) == 0
run_blocks(40)   # 预热（脚本 VM 状态稳定）
run_blocks(3)
p = peak()
print("2) enabled gain: out_peak=%.4f (expect 0.6)" % p)
assert abs(p - 0.6) < 0.01, p

# 3) 停用 → 直通
set_i("liveprog.enable", 0)
run_blocks(3)
p = peak()
print("3) disabled: out_peak=%.4f (expect 0.3)" % p)
assert abs(p - 0.3) < 0.01, p

# 4) 语法错误 → E_PARAM + 文案
bad = "@init\nthis is not eel (((\n@sample\nspl0 *= 2;\n"
rc = set_str("liveprog.code", bad)
err = dll.auradsp_last_error(h).decode()
st = get_i("liveprog.status")
print("4) bad code rc=%d status=%d err=%r" % (rc, st, err))
assert rc != 0 and st != 1 and "Syntax error" in err

# 5) 重新加载好脚本恢复 + 滑块值保持
rc = set_str("liveprog.code", script)
st = get_i("liveprog.status")
set_i("liveprog.enable", 1)
run_blocks(40); run_blocks(3)
p = peak()
print("5) reload ok rc=%d status=%d, slider1 persisted=%.1f -> peak=%.4f" % (
    rc, st, get_f("liveprog.param1"), p))
assert rc == 0 and st == 1 and abs(p - 0.6) < 0.01

# 5b) 滑块 2..8 set/get 对称（param1 已在 2)/5) 覆盖）
for _s in range(2, 9):
    assert set_f("liveprog.param%d" % _s, 0.5 * _s) == 0
    assert abs(get_f("liveprog.param%d" % _s) - 0.5 * _s) < 1e-6
print("5b) sliders 2..8 roundtrip ok")

# 6) 代码回读
rc, code_out = get_str("liveprog.code")
print("6) code roundtrip rc=%d match=%s len=%d" % (rc, code_out == script, len(code_out)))
assert rc == 0 and code_out == script

# 7) unload → status 0 + 直通
assert set_i("liveprog.unload", 0) == 0
st = get_i("liveprog.status")
en = get_i("liveprog.enable")
run_blocks(3)
p = peak()
print("7) unload: status=%d enable=%d peak=%.4f" % (st, en, p))
assert st == 0 and en == 0 and abs(p - 0.3) < 0.01

# 8) [P-038] 环境感知变量 dev_srate / srate / num_ch / nch 验证
env_script = """@init
ok = 0;
@sample
spl0 = (dev_srate == 48000 && srate == 48000 && num_ch == 2 && nch == 2) ? 0.75 : 0.1;
spl1 = spl0;
"""
assert set_str("liveprog.code", env_script) == 0
assert set_i("liveprog.enable", 1) == 0
run_blocks(20)
p = peak()
print("8) env variables perception in 2ch: out_peak=%.4f (expect 0.75)" % p)
assert abs(p - 0.75) < 0.01, p

# 8b) 切换声道数到 6 → num_ch / nch 动态同步
buf6 = (ctypes.c_float * (N * 6))()
out6 = (ctypes.c_float * (N * 6))()
env_script_6ch = """@init
ok = 0;
@sample
spl0 = (num_ch == 6 && nch == 6) ? 0.85 : 0.1;
spl1 = spl0;
"""
assert set_i("channels.count", 6) == 0
assert set_str("liveprog.code", env_script_6ch) == 0
# 限幅器显式关掉再测：矩阵模式（channels.mode 默认 0）下 liveprog 只改写折叠后的
# L/R，上混回 6ch 时全部输出乘固定能量归一 n=1/sqrt(2.5)（RV27 ENG-08），
# 中置按 C=0.4472*(L+R) 回填——开着限幅器（默认开）时 FL/FR 会被压到门限
# 以内，本步测的「环境变量感知」就被限幅搅浑。逐声道断言，不再取全声道峰值。
assert set_i("limiter.enable", 0) == 0
# RV22-TST-09 / Phase 0：6ch 全声道有源是真多声道，走粘滞离散链，
# liveprog 只改 spl0/spl1、C 直通 0.3，矩阵回填前提已不存在。
# 矩阵前提改用纯 FL/FR 立体声源 + upmix_fill=1 无条件回填。
assert set_i("channels.upmix_fill", 1) == 0
for _ in range(20):
    for n in range(N):
        for c in range(6):
            buf6[6*n + c] = 0.3 if c < 2 else 0.0
    dll.auradsp_process(h, buf6, out6, N)
fl6 = max(abs(out6[6*i + 0]) for i in range(N))
fr6 = max(abs(out6[6*i + 1]) for i in range(N))
c6 = max(abs(out6[6*i + 2]) for i in range(N))
n_mx = 0.63245553
print("8b) env variables perception in 6ch: FL=%.4f FR=%.4f C=%.4f (expect 0.85*n / 0.85*n / 0.85*2*k*n)" % (fl6, fr6, c6))
assert abs(fl6 - 0.85 * n_mx) < 0.01, fl6
assert abs(fr6 - 0.85 * n_mx) < 0.01, fr6
assert abs(c6 - 0.85 * 2 * 0.70710678 * n_mx) < 0.01, c6
set_i("channels.upmix_fill", 0)
# 8c) 真多声道（全声道有源）→ 离散链：C 不经脚本直通
for _ in range(20):
    for n in range(N):
        for c in range(6):
            buf6[6*n + c] = 0.3
    dll.auradsp_process(h, buf6, out6, N)
fl6 = max(abs(out6[6*i + 0]) for i in range(N))
c6 = max(abs(out6[6*i + 2]) for i in range(N))
print("8c) discrete 6ch: FL=%.4f C=%.4f (expect 0.85 / 0.30 passthrough)" % (fl6, c6))
assert abs(fl6 - 0.85) < 0.01, fl6
assert abs(c6 - 0.3) < 0.01, c6
set_i("limiter.enable", 1)
set_i("channels.count", 2)

# 9) [P-039] 验证 @slider 段独立编译与滑块更新计算
slider_script = """slider1:1.0<0,5,0.1>Volume
@init
srate = (srate > 0) ? srate : 48000;
dbg = 1;
@slider
vol = slider1 * 2.0;
@sample
spl0 *= vol;
spl1 *= vol;
"""
assert set_str("liveprog.code", slider_script) == 0
assert set_f("liveprog.param1", 1.5) == 0
assert set_i("liveprog.enable", 1) == 0
for _ in range(20):
    for i in range(N*2): buf[i] = 0.2
    dll.auradsp_process(h, buf, out, N)
p_slider = peak()
print("9) @slider section runtime exec: out_peak=%.4f (expect 0.60)" % p_slider)
assert abs(p_slider - 0.60) < 0.01, p_slider

# 10) [P-053] 执行预算与阻塞内建拒绝（2026-11-24 审查 H1）
import time as _time
# 10a) sleep() 编译期拒绝（校验器）：status 不得为 1
rc = set_str("liveprog.code", "@init\nsleep(1000);\n@sample\nspl0 = spl0;")
st = get_i("liveprog.status")
print("10a) sleep rejected at compile: rc=%d status=%d" % (rc, st))
assert st != 1, "sleep() must be rejected at compile time"
# 10b) loop(2000000000) 在 @sample：预算强制截断，process 迅速返回
# 且通路存活（无预算时本用例等于事实挂死，不设超时即门禁自证）。
assert set_str("liveprog.code",
               "@init\nx = 0;\n@sample\nloop(2000000000, x += 1);\nspl0 *= 0.5;\nspl1 *= 0.5;") == 0
assert set_i("liveprog.enable", 1) == 0
for i in range(N*2): buf[i] = 0.3
t0 = _time.time()
for _ in range(3):
    dll.auradsp_process(h, buf, out, N)
dt = _time.time() - t0
p10 = peak()
print("10b) huge loop truncated: %.2fs for 3 blocks, peak=%.4f (expect 0.15)" % (dt, p10))
assert dt < 10.0, dt
assert abs(p10 - 0.15) < 0.01, p10
# 10c) @init 大循环在预算内（300 万 < 400 万）应完整执行
assert set_str("liveprog.code",
               "@init\nx = 0;\nloop(3000000, x += 1);\n@sample\nspl0 = (x == 3000000) ? spl0 : 0;") == 0
assert get_i("liveprog.status") == 1
for i in range(N*2): buf[i] = 0.3
dll.auradsp_process(h, buf, out, N)
p10c = peak()
print("10c) @init 3M loop completes: peak=%.4f (expect 0.30)" % p10c)
assert abs(p10c - 0.30) < 0.01, p10c

print("PASS: liveprog engine flow all OK")

