"""smoke_config_and_matrix.py — 验证 AppConfig 接线(D1) 与多声道矩阵混音(D8/ADR-003)

覆盖：
  [1] gate.maxIrSeconds / gate.maxFileMb 真正改变 FileGate 行为（D1）
  [2] viz.fftSize 参数校验与生效（D1）
  [3] channels.count 声道数契约：只接受 2/6/8（D8）
  [4] 5.1 矩阵：LFE 直通 / 环绕并入 L&R / 上混回填（D8）
  [5] 立体声路径未被多声道改造影响（D8 不回归保证）
"""
import ctypes
import math
import os
import struct
import sys
import tempfile

# --- engine_artifact：引擎产物路径的唯一解析入口（P2，2026-12-12）---
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _tmpcleanup import remove_tree_with_retry, warn_if_failed  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DLL = os.environ.get("AURADSP_DLL") or EA.require_engine_lib()
if not os.path.exists(DLL):
    print(f"Error: DLL not found at {DLL}")
    sys.exit(1)

lib = ctypes.CDLL(DLL)
lib.auradsp_create.restype = ctypes.c_void_p
lib.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int32]
lib.auradsp_destroy.restype = None
lib.auradsp_destroy.argtypes = [ctypes.c_void_p]
lib.auradsp_process.restype = None
lib.auradsp_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
                                ctypes.POINTER(ctypes.c_float), ctypes.c_int32]
lib.auradsp_set_param.restype = ctypes.c_int32
lib.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
lib.auradsp_get_param.restype = ctypes.c_int32
lib.auradsp_get_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
lib.auradsp_get_latency_ms.restype = ctypes.c_double
lib.auradsp_get_latency_ms.argtypes = [ctypes.c_void_p]

FAILURES = []


def set_i32(h, k, v):
    return lib.auradsp_set_param(h, k.encode(), ctypes.byref(ctypes.c_int32(v)), 4)


def set_f32(h, k, v):
    return lib.auradsp_set_param(h, k.encode(), ctypes.byref(ctypes.c_float(v)), 4)


def get_i32(h, k):
    out = ctypes.c_int32(0)
    rc = lib.auradsp_get_param(h, k.encode(), ctypes.byref(out), 4)
    if rc != 0:
        raise AssertionError(f"get_param {k!r} rc={rc}")  # TST1-28
    return rc, out.value


def get_f32(h, k):
    out = ctypes.c_float(0.0)
    rc = lib.auradsp_get_param(h, k.encode(), ctypes.byref(out), 4)
    if rc != 0:
        raise AssertionError(f"get_param {k!r} rc={rc}")  # TST1-28
    return rc, out.value


def check(cond, label):
    if cond:
        print(f"  PASS  {label}")
    else:
        print(f"  FAIL  {label}")
        FAILURES.append(label)


def new_engine(rate=48000.0, block=2048):
    h = ctypes.c_void_p(lib.auradsp_create(ctypes.c_float(rate), block))
    if not h:
        print("FATAL: auradsp_create failed")
        sys.exit(1)
    return h


def process(h, frames, ch):
    n = frames * ch
    buf = (ctypes.c_float * n)()
    out = (ctypes.c_float * n)()
    return buf, out, ctypes.cast(buf, ctypes.POINTER(ctypes.c_float)), \
        ctypes.cast(out, ctypes.POINTER(ctypes.c_float))


# ---------------------------------------------------------------- [1] FileGate
print("=== [1] gate.maxIrSeconds / gate.maxFileMb 真正生效 (D1) ===")
tmpdir = tempfile.mkdtemp(prefix="aura_gate_")
ir_path = os.path.join(tmpdir, "long.wav")
RATE = 48000
SECONDS = 40.0
frames = int(RATE * SECONDS)
with open(ir_path, "wb") as f:
    # 用衰减正弦而非静音：FileGate 会以 "all-silent IR" 拒收全零 IR，
    # 那样就测不到时长门卫了。
    data = b"".join(
        struct.pack("<h", int(12000 * math.sin(2 * math.pi * 440.0 * n / RATE)
                              * math.exp(-2.0 * n / frames)))
        for n in range(frames))
    hdr = b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVEfmt " + \
        struct.pack("<IHHIIHH", 16, 1, 1, RATE, RATE * 2, 2, 16) + \
        b"data" + struct.pack("<I", len(data))
    f.write(hdr + data)

h = new_engine()
set_i32(h, "channels.mode", 0)

rc, v = get_f32(h, "gate.maxIrSeconds")
check(rc == 0 and abs(v - 30.0) < 1e-4, f"gate.maxIrSeconds 默认 30s (got {v})")
set_f32(h, "gate.maxIrSeconds", 5.0)
rc, v = get_f32(h, "gate.maxIrSeconds")
check(abs(v - 5.0) < 1e-4, f"gate.maxIrSeconds 可写可回读 (got {v})")

buf = ir_path.encode()
n = len(buf)
cbuf = ctypes.create_string_buffer(buf)
rc = lib.auradsp_set_param(h, b"convolver.ir.path", cbuf, n)
# 40s IR 在 5s 上限下必须被拒
check(rc != 0, f"40s IR 在 gate.maxIrSeconds=5 下被拒 (rc={rc})")

set_f32(h, "gate.maxIrSeconds", 60.0)
cbuf = ctypes.create_string_buffer(buf)
rc = lib.auradsp_set_param(h, b"convolver.ir.path", cbuf, n)
check(rc == 0, f"40s IR 在 gate.maxIrSeconds=60 下放行 (rc={rc})")

rc, v = get_f32(h, "gate.maxFileMb")
check(abs(v - 64.0) < 1e-4, f"gate.maxFileMb 默认 64 (got {v})")
set_f32(h, "gate.maxFileMb", 1.0)
cbuf = ctypes.create_string_buffer(buf)
rc = lib.auradsp_set_param(h, b"convolver.ir.path", cbuf, n)
check(rc != 0, f"大文件在 gate.maxFileMb=1 下被拒 (rc={rc})")
lib.auradsp_destroy(h)

# ---------------------------------------------------------------- [2] viz.fftSize
print("\n=== [2] viz.fftSize 参数 (D1) ===")
h = new_engine()
rc, v = get_i32(h, "viz.fftSize")
check(rc == 0 and v == 4096, f"viz.fftSize 默认 4096 (got {v})")
check(set_i32(h, "viz.fftSize", 2048) == 0, "viz.fftSize=2048 接受")
rc, v = get_i32(h, "viz.fftSize")
check(v == 2048, f"viz.fftSize 回读 2048 (got {v})")
check(set_i32(h, "viz.fftSize", 3000) != 0, "viz.fftSize=3000 (非2的幂) 拒绝")
check(set_i32(h, "viz.fftSize", 512) != 0, "viz.fftSize=512 (<1024) 拒绝")
check(set_i32(h, "viz.fftSize", 16384) != 0, "viz.fftSize=16384 (>8192) 拒绝")

# reverb.preset 上界：18=LONGREVERB2；越界会落 switch default → size=0 → 模零 SIGFPE
check(set_i32(h, "reverb.preset", 18) == 0, "reverb.preset=18 (上界) 接受")
check(set_i32(h, "reverb.preset", 19) != 0, "reverb.preset=19 (越界) 拒绝")
check(set_i32(h, "reverb.preset", -3) != 0, "reverb.preset=-3 (越界) 拒绝")
rc, v = get_i32(h, "reverb.preset")
check(v == 18, f"reverb.preset 越界拒绝后保持 18 (got {v})")
lib.auradsp_destroy(h)

# ---------------------------------------------------------------- [3] channels.count
print("\n=== [3] channels.count 契约 (D8) ===")
h = new_engine()
rc, v = get_i32(h, "channels.count")
check(rc == 0 and v == 2, f"channels.count 默认 2 (got {v})")
check(set_i32(h, "channels.count", 4) == 0, "channels.count=4 (Quad) 接受")
check(set_i32(h, "channels.count", 6) == 0, "channels.count=6 (5.1) 接受")
check(set_i32(h, "channels.count", 8) == 0, "channels.count=8 (7.1) 接受")
for bad in (1, 3, 5, 7, 0, -1):
    check(set_i32(h, "channels.count", bad) != 0, f"channels.count={bad} 拒绝")

# 浮点参数必须拒绝 NaN/Inf（否则会绕过 < / > 钳制并污染反馈状态）
base_gain = get_f32(h, "input.gain")[1]
for bad in (float("nan"), float("inf"), float("-inf")):
    rc = set_f32(h, "input.gain", bad)
    check(rc != 0, f"input.gain {bad} 拒绝 (rc={rc})")
check(abs(get_f32(h, "input.gain")[1] - base_gain) < 1e-9,
      "NaN/Inf 拒绝后原值保持不变")
rc, v = get_i32(h, "channels.count")
check(v == 8, f"拒绝后保持原值 8 (got {v})")
lib.auradsp_destroy(h)

# ---------------------------------------------------------------- [4] 5.1 矩阵
print("\n=== [4] 5.1 矩阵下混/上混左右隔离度验证 (Phase 2 ADR-003) ===")
CH = 6   # FL FR C LFE SL SR
F = 256
h = new_engine()
set_i32(h, "channels.count", CH)
set_i32(h, "channels.mode", 0)
set_i32(h, "channels.upmix_fill", 1)  # 矩阵 + 立体声源需显式铺满

# 开一条有增益的处理链，确保矩阵在"处理中"状态下也被正确处理
set_i32(h, "bass.enable", 1)
set_f32(h, "bass.gain", 3.0)

# 用真实音频（440Hz）测试直通与回填
src, dst, sp, dp = process(h, F, CH)
for i in range(F):
    s = 0.25 * math.sin(2 * math.pi * 440.0 * i / 48000.0)
    src[i * CH + 0] = s
    src[i * CH + 1] = s
lib.auradsp_process(h, sp, dp, F)

# 立体声源（仅 FL/FR 有源）走矩阵：无 LFE 输入时输出保持 0。
max_dev = max(abs(dst[i * CH + 3]) for i in range(F))
check(max_dev < 1e-6, f"立体声源矩阵：无 LFE 输入时 LFE 输出 0 (max={max_dev:.2e})")

# 前置 L/R 必须被链处理过：与输入存在可测差异，且幅度在合理范围内
diff = sum(abs(dst[i * CH + 0] - src[i * CH + 0]) for i in range(F)) / F
fl_rms = math.sqrt(sum(dst[i * CH + 0] ** 2 for i in range(F)) / F)
in_rms = 0.25 / math.sqrt(2.0)
check(diff > 1e-3, f"FL 被处理链修改（与输入平均差 {diff:.4f}）")
check(0.2 < fl_rms / in_rms < 3.0,
      f"FL 幅度在合理范围 (in_rms={in_rms:.4f} out_rms={fl_rms:.4f})")

# 环绕声道应被回填（非零，且量级合理）
sl_rms = math.sqrt(sum(dst[i * CH + 4] ** 2 for i in range(F)) / F)
check(sl_rms > 1e-4, f"SL 被上混回填非零 (rms={sl_rms:.4f})")
check(sl_rms < fl_rms, "SL 回填增益小于前置 (0.707 < 1.0)")

lib.auradsp_destroy(h)

# 第三轮 owner 裁定（2026-12-29）：矩阵模式真多声道不再自动切离散；
# SL/SR 有源也走 mx_downmix→立体声链→mx_upmix，按同侧系数合成。
h = new_engine()
set_i32(h, "channels.count", CH)
set_i32(h, "channels.mode", 0)
set_i32(h, "channels.upmix_fill", 1)

def rms6(d, c):
    return math.sqrt(sum(d[i * CH + c] ** 2 for i in range(F)) / F)

for i in range(F):
    for c in range(CH):
        src[i * CH + c] = 0.0
    src[i * CH + 4] = 0.5
lib.auradsp_process(h, sp, dp, F)
check(rms6(dst, 0) > 1e-4 and rms6(dst, 2) > 1e-4 and rms6(dst, 4) > 1e-4,
      "仅 SL（矩阵 fill=1）：FL/C/SL 合成有能量")
check(rms6(dst, 1) < 1e-6 and rms6(dst, 5) < 1e-6 and rms6(dst, 3) < 1e-6,
      "仅 SL（矩阵 fill=1）：FR/SR/LFE 严格静音")

for i in range(F):
    for c in range(CH):
        src[i * CH + c] = 0.0
    src[i * CH + 5] = 0.5
lib.auradsp_process(h, sp, dp, F)
check(rms6(dst, 1) > 1e-4 and rms6(dst, 2) > 1e-4 and rms6(dst, 5) > 1e-4,
      "仅 SR（矩阵 fill=1）：FR/C/SR 合成有能量")
check(rms6(dst, 0) < 1e-6 and rms6(dst, 4) < 1e-6 and rms6(dst, 3) < 1e-6,
      "仅 SR（矩阵 fill=1）：FL/SL/LFE 严格静音")
lib.auradsp_destroy(h)

# ---------------------------------------------------------------- [4b] upmix_fill
print("\n=== [4b] channels.upmix_fill 源活动门控（出厂默认 0） ===")
h = new_engine()
set_i32(h, "channels.count", 8)
set_i32(h, "channels.mode", 0)
rc, v = get_i32(h, "channels.upmix_fill")
check(rc == 0 and v == 0, f"channels.upmix_fill 出厂默认 0（不填充）(got {v})")
check(set_i32(h, "channels.upmix_fill", 1) == 0, "channels.upmix_fill=1 接受")
check(get_i32(h, "channels.upmix_fill")[1] == 1,
      "channels.upmix_fill 回读 1（可显式打开铺满）")
lib.auradsp_destroy(h)

F3 = 256


def run_matrix8(fill, active_ch):
    """8ch 矩阵模式跑一块；active_ch 指定哪些输入声道有信号。

    fill=None 表示不显式设置，使用引擎出厂默认（0）。
    """
    e = new_engine()
    set_i32(e, "channels.count", 8)
    set_i32(e, "channels.mode", 0)
    if fill is not None:
        set_i32(e, "channels.upmix_fill", fill)
    s, d, sp_, dp_ = process(e, F3, 8)
    for i in range(F3):
        v = 0.25 * math.sin(2 * math.pi * 440.0 * i / 48000.0)
        for c in range(8):
            s[i * 8 + c] = v if c in active_ch else 0.0
    lib.auradsp_process(e, sp_, dp_, F3)
    return e, d


# 立体声源（仅 FL/FR 有信号）
e0, d_off = run_matrix8(0, {0, 1})
e1, d_up = run_matrix8(1, {0, 1})
bad = max(abs(d_off[i * 8 + c]) for i in range(F3) for c in (2, 4, 5, 6, 7))
check(bad < 1e-6,
      f"upmix_fill=0 时立体声源 C/SL/SR/BL/BR 逐样本为 0 (max={bad:.2e})")
# 出厂默认（不显式设置）即不填充：立体声 8ch 下 C/SL/SR/BL/BR 必须为 0
e_def, d_def = run_matrix8(None, {0, 1})
bad_def = max(abs(d_def[i * 8 + c]) for i in range(F3) for c in (2, 4, 5, 6, 7))
check(bad_def < 1e-6,
      f"出厂默认（未设置）时 C/SL/SR/BL/BR 逐样本为 0 (max={bad_def:.2e})")
lib.auradsp_destroy(e_def)
# FL/FR 必须与现状（fill=1）逐样本一致
dev = max(abs(d_up[i * 8 + c] - d_off[i * 8 + c])
          for i in range(F3) for c in (0, 1))
check(dev < 1e-6, f"upmix_fill 开关不影响 FL/FR (max dev={dev:.2e})")
# 显式 fill=1 仍必须铺开
c_rms = math.sqrt(sum(d_up[i * 8 + 2] ** 2 for i in range(F3)) / F3)
check(c_rms > 1e-4, f"显式 upmix_fill=1 仍铺满 C (rms={c_rms:.4f})")
lib.auradsp_destroy(e0)
lib.auradsp_destroy(e1)

# LFE 直通在门控下不变；且无源环绕保持 0
e, d = run_matrix8(0, {3})
lfe_dev = max(abs(d[i * 8 + 3] - 0.25 * math.sin(2 * math.pi * 440.0 * i / 48000.0))
              for i in range(F3))
check(lfe_dev < 1e-6, f"门控下 LFE 仍逐样本直通 (max dev={lfe_dev:.2e})")
surr = max(abs(d[i * 8 + c]) for i in range(F3) for c in (2, 4, 5, 6, 7))
check(surr < 1e-6, f"仅 LFE 有源时环绕声道保持 0 (max={surr:.2e})")
lib.auradsp_destroy(e)


def run_matrix8_dither():
    """FL 有源，其余声道带 ±1 LSB 量化抖动（模拟 int16 链路：Windows
    混音器向 int16 端点渲染时的 dither），fill=0 跑一块。"""
    e = new_engine()
    set_i32(e, "channels.count", 8)
    set_i32(e, "channels.mode", 0)
    set_i32(e, "channels.upmix_fill", 0)
    s, d, sp_, dp_ = process(e, F3, 8)
    lsb = 1.0 / 32768.0
    for i in range(F3):
        v = 0.25 * math.sin(2 * math.pi * 440.0 * i / 48000.0)
        for c in range(8):
            s[i * 8 + c] = v if c == 0 else (((i * 31 + c * 17) % 3) - 1) * lsb
    lib.auradsp_process(e, sp_, dp_, F3)
    return e, d


# 第三十九轮定罪回归：int16 抖动不得击穿门控（严格判零时无声道被误判
# 有源、C/SL/BL 会按铺满系数亮起，VAIO 实机即此形态）
e, d = run_matrix8_dither()
bad = max(abs(d[i * 8 + c]) for i in range(F3) for c in (2, 4, 5, 6, 7))
check(bad < 1e-6,
      f"±1 LSB 抖动下门控仍成立：C/SL/SR/BL/BR 为 0 (max={bad:.2e})")
lib.auradsp_destroy(e)


def run_matrix8_quiet():
    """仅 SL 有 -54 dBFS 级真实信号（2e-3），fill=0 跑一块。"""
    e = new_engine()
    set_i32(e, "channels.count", 8)
    set_i32(e, "channels.mode", 0)
    set_i32(e, "channels.upmix_fill", 0)
    s, d, sp_, dp_ = process(e, F3, 8)
    for i in range(F3):
        v = 2e-3 * math.sin(2 * math.pi * 440.0 * i / 48000.0)
        for c in range(8):
            s[i * 8 + c] = v if c == 4 else 0.0
    lib.auradsp_process(e, sp_, dp_, F3)
    return e, d


# 阈值不得吞真实微弱信号：2e-3 仍判有源 → 矩阵门控回填 SL，FL 收到下混
e, d = run_matrix8_quiet()
sl_rms = math.sqrt(sum(d[i * 8 + 4] ** 2 for i in range(F3)) / F3)
fl_rms = math.sqrt(sum(d[i * 8 + 0] ** 2 for i in range(F3)) / F3)
fr_rms = math.sqrt(sum(d[i * 8 + 1] ** 2 for i in range(F3)) / F3)
check(sl_rms > 1e-4, f"微弱真实信号（2e-3）仍判有源：SL 回填出现 (rms={sl_rms:.2e})")
check(fl_rms > 1e-4, f"微弱真实信号（2e-3）矩阵：FL 收到下混 (rms={fl_rms:.2e})")
check(fr_rms < 1e-6, f"微弱真实信号（2e-3）矩阵：FR 不串扰 (rms={fr_rms:.2e})")
lib.auradsp_destroy(e)

# 第三轮 owner 裁定：8ch 矩阵 fill=1 单声道亮灯模式（同侧 SL=BL、SR=BR）
print("\n=== [4b-2] 矩阵上混单声道亮灯模式（fill=1） ===")
LIT = {
    0: ({0, 2, 4, 6}, {1, 3, 5, 7}, "FL"),
    1: ({1, 2, 5, 7}, {0, 3, 4, 6}, "FR"),
    2: ({0, 1, 2, 4, 5, 6, 7}, {3}, "C"),
    3: ({3}, {0, 1, 2, 4, 5, 6, 7}, "LFE"),
    4: ({0, 2, 4, 6}, {1, 3, 5, 7}, "SL"),
    5: ({1, 2, 5, 7}, {0, 3, 4, 6}, "SR"),
    6: ({0, 2, 4, 6}, {1, 3, 5, 7}, "BL"),
    7: ({1, 2, 5, 7}, {0, 3, 4, 6}, "BR"),
}
for ch_in, (lit, dark, name) in LIT.items():
    e, d = run_matrix8(1, {ch_in})
    rms = [math.sqrt(sum(d[i * 8 + c] ** 2 for i in range(F3)) / F3)
           for c in range(8)]
    ok_lit = all(rms[c] > 1e-4 for c in lit)
    ok_dark = all(rms[c] < 1e-6 for c in dark)
    check(ok_lit and ok_dark,
          f"矩阵 fill=1 仅 {name}：亮灯 {sorted(lit)}，其余静音 "
          f"(rms={[round(v, 4) for v in rms]})")
    if ch_in in (4, 6):
        check(abs(d[4] - d[6]) < 1e-6, "矩阵 fill=1：SL 与 BL 同取 L")
    if ch_in in (5, 7):
        check(abs(d[5] - d[7]) < 1e-6, "矩阵 fill=1：SR 与 BR 同取 R")
    lib.auradsp_destroy(e)

# ---------------------------------------------------------------- [4c] 输出目标
print("\n=== [4c] spatial.output / 矩阵安全 ===")

# C-only 真多声道在矩阵模式下按矩阵系数合成：C=(L+R)*0.4472，
# L=R=C*0.7071 → C_out=C*0.63245553（固定能量归一 n=1/sqrt(2.5)）。
e = new_engine()
set_i32(e, "channels.count", 6)
set_i32(e, "channels.mode", 0)
s, d, sp_, dp_ = process(e, F3, 6)
for i in range(F3):
    for c in range(6):
        s[i * 6 + c] = 0.0
    s[i * 6 + 2] = 0.25 * math.sin(2 * math.pi * 440.0 * i / 48000.0)
lib.auradsp_process(e, sp_, dp_, F3)
c_rms = math.sqrt(sum(d[i * 6 + 2] ** 2 for i in range(F3)) / F3)
want_c = 0.63245553 * (0.25 / math.sqrt(2.0))
check(0.8 * want_c < c_rms < 1.2 * want_c,
      f"C-only 矩阵模式按 0.632x 合成 (rms={c_rms:.4f} want~{want_c:.4f})")
fl_rms = math.sqrt(sum(d[i * 6 + 0] ** 2 for i in range(F3)) / F3)
check(fl_rms > 1e-4, f"C-only 矩阵模式 FL 收到下混 (rms={fl_rms:.4f})")
lib.auradsp_destroy(e)


def run_matrix_spatial(output, enable):
    e = new_engine()
    set_i32(e, "channels.count", 6)
    set_i32(e, "channels.mode", 0)
    set_i32(e, "spatial.enable", enable)
    set_i32(e, "spatial.binaural", 0)
    set_i32(e, "spatial.output", output)
    set_f32(e, "spatial.room", 0.0)
    s, d, sp_, dp_ = process(e, F3, 6)
    for i in range(F3):
        for c in range(6):
            s[i * 6 + c] = 0.0
        v = 0.25 * math.sin(2 * math.pi * 440.0 * i / 48000.0)
        s[i * 6 + 0] = v
        s[i * 6 + 1] = v
    lib.auradsp_process(e, sp_, dp_, F3)
    return e, bytes(d)


# 扬声器目标下，矩阵模式必须跳过虚拟器（BUG-S04）：与 spatial 关闭逐字节一致。
ea, da = run_matrix_spatial(2, 1)
eb, db = run_matrix_spatial(2, 0)
check(da == db,
      "扬声器目标下矩阵模式跳过虚拟器（与 spatial off 逐字节一致）")
lib.auradsp_destroy(ea)
lib.auradsp_destroy(eb)

# LFE 在矩阵模式绕过 post gain/限幅（BUG-S03 部分风险），出口安全卫士必须
# 至少把爆音 LFE 钳到 ±10、NaN 归零。
e = new_engine()
set_i32(e, "channels.count", 6)
set_i32(e, "channels.mode", 0)
s, d, sp_, dp_ = process(e, 64, 6)
for i in range(64):
    for c in range(6):
        s[i * 6 + c] = 0.0
    s[i * 6 + 3] = 999.0 if i % 2 == 0 else float('nan')
lib.auradsp_process(e, sp_, dp_, 64)
lfe_vals = [d[i * 6 + 3] for i in range(64)]
check(all((v == v) and abs(v) <= 10.0 for v in lfe_vals),
      "矩阵 LFE 出口安全卫士钳位/清洗")
lib.auradsp_destroy(e)


def run_matrix51(fill):
    """5.1 全声道有源：用于逐样本回归。"""
    e = new_engine()
    set_i32(e, "channels.count", 6)
    set_i32(e, "channels.mode", 0)
    set_i32(e, "channels.upmix_fill", fill)
    s, d, sp_, dp_ = process(e, F3, 6)
    for i in range(F3):
        v = 0.25 * math.sin(2 * math.pi * 440.0 * i / 48000.0)
        for c in range(6):
            s[i * 6 + c] = v
    lib.auradsp_process(e, sp_, dp_, F3)
    return e, d


ea, d_on = run_matrix51(1)
eb, d_off51 = run_matrix51(0)
dev51 = max(abs(d_on[i * 6 + c] - d_off51[i * 6 + c])
            for i in range(F3) for c in range(6))
check(dev51 < 1e-6,
      f"5.1 全声道有源时开/关逐样本一致（无回归, max dev={dev51:.2e}）")
lib.auradsp_destroy(ea)
lib.auradsp_destroy(eb)

# ---------------------------------------------------------------- [5] 离散多声道与声道掩码
print("\n=== [5] 离散多声道与声道独立掩码 (Phase B Category A) ===")
h = new_engine()
set_i32(h, "channels.count", 6)
check(set_i32(h, "channels.mode", 1) == 0, "channels.mode=1 (离散多声道模式) 接受")
rc, v = get_i32(h, "channels.mode")
check(v == 1, f"channels.mode 回读 1 (got {v})")

# 验证 channel_mask 参数读写及别名映射
rc, v = get_i32(h, "filter.channels")
check(rc == 0 and v == 0xFF, f"filter.channels 默认 0xFF (got 0x{v:02X})")
set_i32(h, "filter.channel_mask", 0x01) # 仅 FL 生效
rc, v = get_i32(h, "filter.channels")
check(v == 0x01, f"filter.channels 回读 0x01 (got 0x{v:02X})")

# 开启高通滤波器 (HPF @ 500Hz)
set_i32(h, "filter.enable", 1)
set_i32(h, "filter.type", 0) # HPF
set_f32(h, "filter.freq", 500.0)
set_f32(h, "filter.q", 0.707)

# 输入 100Hz 纯低频信号（在 500Hz HPF 阻带内）
src, dst, sp, dp = process(h, F, 6)
for i in range(F):
    s = 0.5 * math.sin(2 * math.pi * 100.0 * i / 48000.0)
    for c in range(6):
        src[i * 6 + c] = s
lib.auradsp_process(h, sp, dp, F)

# 断言：FL（c=0）被深度滤波衰减（输出与输入有显著差异）
fl_diff = sum(abs(dst[i * 6 + 0] - src[i * 6 + 0]) for i in range(F)) / F
check(fl_diff > 0.05, f"FL (mask命中) 受到明显高通滤波 (diff={fl_diff:.4f})")

# 断言：其余声道 (FR, C, LFE, SL, SR) 未在 mask 内，100% 逐样本原样直通！
other_max_dev = 0.0
for c in range(1, 6):
    for i in range(F):
        dev = abs(dst[i * 6 + c] - src[i * 6 + c])
        other_max_dev = max(other_max_dev, dev)
check(other_max_dev < 1e-6, f"未选中声道 (FR/C/LFE/SL/SR) 100% 逐样本直通 (max dev={other_max_dev:.2e})")

# 翻转掩码：仅 FR 生效 (0x02)
set_i32(h, "filter.channels", 0x02)
lib.auradsp_process(h, sp, dp, F)
fr_diff = sum(abs(dst[i * 6 + 1] - src[i * 6 + 1]) for i in range(F)) / F
fl_dev = max(abs(dst[i * 6 + 0] - src[i * 6 + 0]) for i in range(F))
check(fr_diff > 0.05, f"FR (mask命中) 受到滤波 (diff={fr_diff:.4f})")
check(fl_dev < 1e-6, f"FL (mask未命中) 恢复 100% 直通 (dev={fl_dev:.2e})")

lib.auradsp_destroy(h)

# ---------------------------------------------------------------- [5b] LFE NaN 卫士
print("\n=== [5b] mode-0 LFE 直通不得绕过 NaN/Inf 卫士 ===")
h = new_engine()
set_i32(h, "channels.count", 6)
F2 = 128
src, dst, sp, dp = process(h, F2, 6)
for i in range(F2):
    for c in range(6):
        src[i * 6 + c] = 0.0
    src[i * 6 + 3] = float("nan")  # LFE 注入 NaN
lib.auradsp_process(h, sp, dp, F2)
lfe_bad = sum(1 for i in range(F2)
              if not math.isfinite(dst[i * 6 + 3]))
check(lfe_bad == 0, f"LFE 输出 NaN/Inf 被清零 (bad={lfe_bad})")
lib.auradsp_destroy(h)

# ---------------------------------------------------------------- [6] 立体声不回归
print("\n=== [6] 立体声路径不受多声道改造影响 ===")
h = new_engine()
N = 512
src, dst, sp, dp = process(h, N, 2)
for i in range(N):
    src[i * 2] = 0.4 * math.sin(2 * math.pi * 440.0 * i / 48000.0)
    src[i * 2 + 1] = 0.3 * math.sin(2 * math.pi * 660.0 * i / 48000.0)
lib.auradsp_process(h, sp, dp, N)
in_rms = math.sqrt(sum((src[i * 2] ** 2) for i in range(N)) / N)
out_rms = math.sqrt(sum((dst[i * 2] ** 2) for i in range(N)) / N)
check(0.5 < out_rms / in_rms < 2.0,
      f"立体声直通比例合理 (in={in_rms:.4f} out={out_rms:.4f})")
lib.auradsp_destroy(h)

# ---------------------------------------------------------------- [7] 默认值对齐
print("\n=== [7] 引擎默认值对齐 Dart ParamDefaults ===")
h = new_engine()
check(abs(get_f32(h, "gate.range")[1] + 60.0) < 1e-6,
      f"gate.range 默认 -60 (got {get_f32(h, 'gate.range')[1]})")
check(abs(get_f32(h, "limiter.threshold")[1] + 0.1) < 1e-6,
      f"limiter.threshold 默认 -0.1 (got {get_f32(h, 'limiter.threshold')[1]})")
check(abs(get_f32(h, "dyneq.b1.release")[1] - 120.0) < 1e-6,
      f"dyneq.b1.release 默认 120 (got {get_f32(h, 'dyneq.b1.release')[1]})")
check(abs(get_f32(h, "dyneq.b3.release")[1] - 120.0) < 1e-6,
      f"dyneq.b3.release 默认 120 (got {get_f32(h, 'dyneq.b3.release')[1]})")
lib.auradsp_destroy(h)

# ------------------------------------------------ [4d] 矩阵/离散路由由 mode 单判
print("\n=== [4d] 矩阵模式恒矩阵、离散模式恒离散（第三轮 owner 裁定） ===")
F4 = 256
CH4 = 6


def _feed_6(e, active_ch, f4=F4):
    n = f4 * CH4
    src = (ctypes.c_float * n)()
    out = (ctypes.c_float * n)()
    for i in range(f4):
        v = 0.25 * math.sin(2 * math.pi * 440.0 * i / 48000.0)
        for c in range(CH4):
            src[i * CH4 + c] = v if c in active_ch else 0.0
    lib.auradsp_process(e, src, out, f4)
    return out


e = new_engine(48000.0, F4)
set_i32(e, "channels.count", CH4)
set_i32(e, "channels.mode", 0)
set_i32(e, "reverb.preset", -1)
base_lat4 = lib.auradsp_get_latency_ms(e)
set_i32(e, "reverb.preset", 5)
check(get_i32(e, "reverb.engine")[1] == 0 and
      abs(lib.auradsp_get_latency_ms(e) - base_lat4 - 30.0) < 0.01,
      "初始矩阵：立体声内容 → vendor 0 / +30ms")
_feed_6(e, {0, 1})
check(get_i32(e, "reverb.engine")[1] == 0,
      "纯 FL/FR 块后仍矩阵 vendor")
# 矩阵模式真多声道块（SL 有源）不再自动切离散：仍 vendor 0 / +30ms
_feed_6(e, {0, 4})
check(get_i32(e, "reverb.engine")[1] == 0 and
      abs(lib.auradsp_get_latency_ms(e) - base_lat4 - 30.0) < 0.01,
      "矩阵模式真多声道仍 vendor 0 / +30ms（不自动离散）")
# 显式切离散 → MC FDN 1 / 0ms
set_i32(e, "channels.mode", 1)
_feed_6(e, {0, 4})
check(get_i32(e, "reverb.engine")[1] == 1 and
      abs(lib.auradsp_get_latency_ms(e) - base_lat4) < 0.01,
      "离散模式：MC FDN 1 / 0ms")
# 切回矩阵 → vendor 0 / +30ms
set_i32(e, "channels.mode", 0)
_feed_6(e, {0, 4})
check(get_i32(e, "reverb.engine")[1] == 0 and
      abs(lib.auradsp_get_latency_ms(e) - base_lat4 - 30.0) < 0.01,
      "切回矩阵：vendor 0 / +30ms")
lib.auradsp_destroy(e)

try:
    # B5 E4：健壮清理（有限重试 + 失败告警），替代静默的
    # except OSError: pass——后者正是历史泄漏无人发现的原因。
    ok = remove_tree_with_retry(tmpdir)
    warn_if_failed(tmpdir, ok, "smoke_config_and_matrix")
except Exception as ex:  # noqa: BLE001 - 清理路径不让任何异常翻车测试
    print(f"[WARN] 临时目录清理异常：{ex}", file=sys.stderr)

print()
if FAILURES:
    print(f"FAILED ({len(FAILURES)}):")
    for f in FAILURES:
        print("  -", f)
    sys.exit(1)
print("ALL TESTS PASSED: AppConfig wiring (D1) + multichannel matrix (D8/ADR-003) 100% OK!")
