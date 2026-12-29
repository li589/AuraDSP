"""smoke_mc_channel_levels.py — ADR-003 Phase B 多声道电平遥测验收（ABI v2）。

设计文档：docs/20-执行/多声道电平PhaseB设计-2026-10-24.md §7 验证矩阵。

覆盖：
  [0] ABI 版本门禁：auradsp_abi() == 2（防 Dart/ctypes 结构体静默错位）
  [1] ch=8 逐声道异幅信号 → channel_levels 逐声道 == 20log10(幅值)
  [2] ch=6 同上
  [3] gate 深门限 → stage_ch[13] 逐声道动态更新、stage_ch[12] 保持输入原值
  [4] filter(LP) 开 → stage_ch[15] 行被真实更新（MC 采样非 stale）
  [5] vendor 段（第四十九轮 S1 分工口径）→ 补接 tap 的六级
      （0/1/3/4/10/11）stage_ch[2..7] 为逐声道实测值；立体声对
      本性的六级（2/5/6/7/8/9）[2..7] == -120（诚实暗列）；
      全部 12 级 [0]/[1] 与 stage_levels_l/r 逐位一致
  [6] GR 槽 → stage_ch[24..29][*] == -120（单值语义）
  [7] stereo 回归（MC→stereo 切换）→ channel_levels[0]/[1] == level_l/r 逐位一致；
      stage_ch[*][0]/[1] == stage_levels_l/r；stage_ch[*][2..7] == -120（无 MC 残留泄漏）

测试信号纪律：逐声道异幅（0.5/2^c）即位置编码——常量同幅信号对结构错误零分辨力。
"""
import ctypes
import math
import os
import sys

# --- engine_artifact：引擎产物路径的唯一解析入口（P2，2026-12-12）---
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DLL = os.environ.get("AURADSP_DLL") or EA.require_engine_lib()
if not os.path.exists(DLL):
    print(f"Error: DLL not found at {DLL}")
    sys.exit(1)

STAGE_MAX = 32
CH_MAX = 8
VIZ_BANDS = 32
SR = 48000.0
BLOCK = 512

FAILURES = []


def check(cond, label, detail=""):
    if cond:
        print(f"  PASS  {label}")
    else:
        print(f"  FAIL  {label}  {detail}")
        FAILURES.append(label)


# --- VizFrame 单一来源（§7-1 ABI 镜像门禁）---
# ctypes 镜像只在 tools/lib/viz_frame.py 定义一次，这里不再手抄。
# 手抄件的危险：头文件 sizeof 改了却漏改某个脚本 → 脚本按旧尺寸申请缓冲、
# 引擎按新尺寸写 → 静默堆越界（审查 A1/A2/A3 三处即此）。viz_frame 导入时
# 自带 sizeof / ABI 版本哨兵，出错就地抛 AssertionError。
_VIZ_ROOT = os.path.dirname(os.path.abspath(__file__))
while not os.path.isfile(os.path.join(_VIZ_ROOT, 'tools', 'lib', 'viz_frame.py')):
    _VIZ_PARENT = os.path.dirname(_VIZ_ROOT)
    if _VIZ_PARENT == _VIZ_ROOT:
        raise ImportError('未找到 tools/lib/viz_frame.py（VizFrame 的唯一定义处）')
    _VIZ_ROOT = _VIZ_PARENT
if os.path.join(_VIZ_ROOT, 'tools', 'lib') not in sys.path:
    sys.path.insert(0, os.path.join(_VIZ_ROOT, 'tools', 'lib'))
from viz_frame import VizFrame  # noqa: E402


lib = ctypes.CDLL(DLL)
lib.auradsp_abi.restype = ctypes.c_uint32
lib.auradsp_abi.argtypes = []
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
lib.auradsp_viz_read.restype = ctypes.c_uint32
lib.auradsp_viz_read.argtypes = [ctypes.c_void_p,
                                 ctypes.POINTER(VizFrame), ctypes.c_uint32]


def set_i32(h, k, v):
    return lib.auradsp_set_param(h, k.encode(), ctypes.byref(ctypes.c_int32(v)), 4)


def set_f32(h, k, v):
    return lib.auradsp_set_param(h, k.encode(), ctypes.byref(ctypes.c_float(v)), 4)


def set_str(h, k, s):
    bs = s.encode("utf-8")
    return lib.auradsp_set_param(h, k.encode(), bs, len(bs))


def db(x):
    return 20.0 * math.log10(x) if x > 1e-6 else -120.0


def ch_level(f, stage, ch):
    return f.stage_ch_levels[stage * CH_MAX + ch]


def new_engine():
    h = lib.auradsp_create(SR, BLOCK)
    if not h:
        print("FATAL: auradsp_create failed")
        sys.exit(1)
    return h


# 显式关闭一切可能改动幅值的效果器，保证直通基线。
# （limiter 默认开 —— PARAM 表 limiter_enable{1}，必须显式关。）
OFF_LIST = [
    ("limiter.enable", 0), ("gate.enable", 0), ("filter.enable", 0),
    ("shelf.enable", 0), ("dyneq.enable", 0), ("tube.enable", 0),
    ("exciter.enable", 0), ("loudness.enable", 0), ("haas.enable", 0),
    ("spatial.enable", 0), ("bassmono.enable", 0), ("bass.enable", 0),
    ("reverb.preset", -1), ("convolver.enable", 0), ("ddc.enable", 0),
    ("liveprog.enable", 0), ("arbmag.enable", 0), ("comp.enable", 0),
    ("eq.enable", 0), ("crossfeed.enable", 0),
]


def silence_all(h):
    for k, v in OFF_LIST:
        rc = set_i32(h, k, v)
        assert rc == 0, f"silence_all: {k}={v} rejected (rc={rc})"


def feed(h, ch, amps, blocks):
    """逐声道异幅恒定信号（amps 即位置编码），跑 blocks 块。"""
    inb = (ctypes.c_float * (BLOCK * ch))()
    outb = (ctypes.c_float * (BLOCK * ch))()
    for _ in range(blocks):
        for i in range(BLOCK):
            base = i * ch
            for c in range(ch):
                inb[base + c] = amps[c]
        lib.auradsp_process(h, inb, outb, BLOCK)
    return outb


def read_last_frame(h, maxn=32):
    arr = (VizFrame * maxn)()
    n = lib.auradsp_viz_read(h, arr, maxn)
    if n == 0:
        return None
    return arr[n - 1]


TOL = 0.5  # dB 直通容差


def assert_passthrough_row(f, stage, amps, tol=TOL, label=""):
    ok = True
    for c in range(len(amps)):
        got = ch_level(f, stage, c)
        if abs(got - db(amps[c])) > tol:
            ok = False
            print(f"      stage[{stage}] ch{c}: got {got:.2f} want {db(amps[c]):.2f}")
    check(ok, f"{label}stage_ch[{stage}] 逐声道 == 输入幅值 ±{tol}dB")


# 第四十九轮 S1 + Batch 2 B2-R2 分工：vendor 索引级中走自研 MC 处理的
# 六级已补接逐声道 tap（sample_stage_mc_vendor）；立体声对本性六级
# （kMcVendorTailStages = {2, 5, 6, 7, 8, 9}）在全关直通与非 FL/FR
# 环绕声道同样按直通电平写实（B2-R2），全 8 路不再保留上一块的陈旧值
# 或虚假静音。两组 [0]/[1] 均须与 stage_levels_l/r 逐位一致。
TAPPED_VENDOR = (0, 1, 3, 4, 10, 11)
PAIR_VENDOR = (2, 5, 6, 7, 8, 9)


def assert_vendor_rows(f, amps):
    ok = True
    for i in range(12):
        if ch_level(f, i, 0) != f.stage_levels_l[i] or \
                ch_level(f, i, 1) != f.stage_levels_r[i]:
            ok = False
            print(f"      vendor[{i}] [0]/[1] 与 L/R 列不一致")
        if i in TAPPED_VENDOR or i in PAIR_VENDOR:
            for c in range(2, len(amps)):
                got = ch_level(f, i, c)
                if abs(got - db(amps[c])) > TOL:
                    ok = False
                    kind = "补接级" if i in TAPPED_VENDOR else "直通写实级"
                    print(f"      vendor[{i}] ch{c}: got {got:.2f} "
                          f"want {db(amps[c]):.2f}（{kind}应逐声道实测）")
    check(ok, "vendor 段 r49/B2-R2 口径：12 级 [2..7] 全声道写实实测；"
              "[0]/[1] 与 L/R 逐位一致")


# ---------------------------------------------------------------- [0] ABI 门禁
print("=== [0] ABI 版本门禁 ===")
abi = lib.auradsp_abi()
check(abi == 2, "auradsp_abi() == 2", f"got {abi}")
check(ctypes.sizeof(VizFrame) == 1600, "ctypes.sizeof(VizFrame) == 1600",
      f"got {ctypes.sizeof(VizFrame)}")

# ---------------------------------------------------------------- [1] ch=8 基线
print("=== [1] ch=8 逐声道异幅 → per-channel 电平 ===")
h = new_engine()
silence_all(h)
assert set_i32(h, "channels.count", 8) == 0
assert set_i32(h, "channels.mode", 1) == 0  # 1 = 离散多声道链
amps8 = [0.5 / (2 ** c) for c in range(8)]
feed(h, 8, amps8, blocks=8)
f = read_last_frame(h)
check(f is not None, "viz 帧可读")
if f:
    check(f.channel_count == 8, "channel_count == 8", f"got {f.channel_count}")
    ok = True
    for c in range(8):
        if abs(f.channel_levels[c] - db(amps8[c])) > TOL:
            ok = False
            print(f"      ch{c}: got {f.channel_levels[c]:.2f} want {db(amps8[c]):.2f}")
    check(ok, "channel_levels 逐声道 == 20log10(幅值) ±0.5dB")
    assert_passthrough_row(f, 12, amps8, label="输入级 ")
    for st in (13, 14, 15, 16, 18, 19):
        assert_passthrough_row(f, st, amps8)
    # Category B（仅 FL/FR 对，Haas 与 Spatial）：ch>=2 恒 -120；ch0/1 与 L/R 列一致
    for st in (17, 20):
        okc = all(ch_level(f, st, c) == -120.0 for c in range(2, 8))
        check(okc, f"stage_ch[{st}][2..7] == -120（Category B 作用域诚实）")
        check(abs(ch_level(f, st, 0) - f.stage_levels_l[st]) < 1e-6 and
              abs(ch_level(f, st, 1) - f.stage_levels_r[st]) < 1e-6,
              f"stage_ch[{st}][0]/[1] == stage_levels_l/r[{st}]")
    # vendor 段：r49 / B2-R2 分工口径（全 12 级均逐声道写实实测）
    assert_vendor_rows(f, amps8)
    # GR 槽：全 -120
    okg = all(ch_level(f, i, c) == -120.0 for i in range(24, 30) for c in range(8))
    check(okg, "GR 槽 stage_ch[24..29][*] == -120（单值语义）")

# ---------------------------------------------------------------- [2] ch=6
print("=== [2] ch=6 逐声道异幅 → per-channel 电平 ===")
assert set_i32(h, "channels.count", 6) == 0
amps6 = [0.5 / (2 ** c) for c in range(6)]
feed(h, 6, amps6, blocks=8)
f = read_last_frame(h)
check(f is not None, "viz 帧可读")
if f:
    check(f.channel_count == 6, "channel_count == 6", f"got {f.channel_count}")
    ok = True
    for c in range(6):
        if abs(f.channel_levels[c] - db(amps6[c])) > TOL:
            ok = False
            print(f"      ch{c}: got {f.channel_levels[c]:.2f} want {db(amps6[c]):.2f}")
    check(ok, "channel_levels 逐声道 == 20log10(幅值) ±0.5dB")
    check(all(f.channel_levels[c] == -120.0 for c in range(6, 8)),
          "channel_levels[6..7] == -120（声道数下降清槽）")
    assert_passthrough_row(f, 12, amps6, label="输入级 ")
    assert_passthrough_row(f, 13, amps6)

# ---------------------------------------------------------------- [3] gate 深门限
print("=== [3] gate 深门限 → stage_ch[13] 动态更新 ===")
assert set_i32(h, "channels.count", 8) == 0
assert set_i32(h, "gate.enable", 1) == 0
assert set_f32(h, "gate.threshold", -30.0) == 0
assert set_f32(h, "gate.range", -80.0) == 0
# ch0 过门（-6dB），ch1 深低于门限（-60dB），其余中等
g_amps = [0.5, 0.001, 0.1, 0.05, 0.05, 0.05, 0.05, 0.05]
feed(h, 8, g_amps, blocks=24)
f = read_last_frame(h)
check(f is not None, "viz 帧可读")
if f:
    ok = all(abs(ch_level(f, 12, c) - db(g_amps[c])) <= TOL for c in range(8))
    check(ok, "stage_ch[12] 保持输入原值（gate 前）")
    check(ch_level(f, 13, 0) >= db(0.5) - 3.0,
          "stage_ch[13][0] 过门不压", f"got {ch_level(f, 13, 0):.2f}")
    check(ch_level(f, 13, 1) <= -70.0,
          "stage_ch[13][1] 深压（range -80dB）", f"got {ch_level(f, 13, 1):.2f}")
    check(abs(ch_level(f, 13, 2) - db(0.1)) <= TOL,
          "stage_ch[13][2] 中等电平不压", f"got {ch_level(f, 13, 2):.2f}")
assert set_i32(h, "gate.enable", 0) == 0

# ---------------------------------------------------------------- [4] filter 行更新
print("=== [4] filter(LP) 开 → stage_ch[15] 行被真实更新 ===")
assert set_i32(h, "filter.enable", 1) == 0
assert set_i32(h, "filter.type", 1) == 0   # LP（对 DC 增益精确 1）
assert set_f32(h, "filter.freq", 1000.0) == 0
feed(h, 8, amps8, blocks=24)
f = read_last_frame(h)
check(f is not None, "viz 帧可读")
if f:
    assert_passthrough_row(f, 15, amps8, tol=1.0, label="filter 后 ")
    check(ch_level(f, 15, 3) != -120.0 or db(amps8[3]) == -120.0,
          "stage_ch[15] 非陈旧值（MC 采样生效）")
assert set_i32(h, "filter.enable", 0) == 0

# ---------------------------------------------------------------- [5][6] 复断言
print("=== [5][6] vendor 段 / GR 槽语义复断言（效果器动过后） ===")
feed(h, 8, amps8, blocks=8)
f = read_last_frame(h)
if f:
    assert_vendor_rows(f, amps8)
    okg = all(ch_level(f, i, c) == -120.0 for i in range(24, 30) for c in range(8))
    check(okg, "GR 槽 stage_ch[24..29][*] == -120")

# ---------------------------------------------------------------- [7] stereo 回归
print("=== [7] stereo 回归（MC→stereo 切换，无残留泄漏） ===")
assert set_i32(h, "channels.count", 2) == 0
assert set_i32(h, "channels.mode", 0) == 0
st_amps = [0.5, 0.25]
feed(h, 2, st_amps, blocks=8)
f = read_last_frame(h)
check(f is not None, "viz 帧可读")
if f:
    check(f.channel_count == 2, "channel_count == 2", f"got {f.channel_count}")
    check(f.channel_levels[0] == f.level_l_dbfs and f.channel_levels[1] == f.level_r_dbfs,
          "channel_levels[0]/[1] == level_l/r_dbfs（逐位一致）",
          f"{f.channel_levels[0]} vs {f.level_l_dbfs}; {f.channel_levels[1]} vs {f.level_r_dbfs}")
    check(all(f.channel_levels[c] == -120.0 for c in range(2, 8)),
          "channel_levels[2..7] == -120")
    oklr = True
    for i in range(STAGE_MAX):
        if 24 <= i <= 29:
            continue  # GR 槽：设计语义 per-channel 恒 -120（单值计量），不与 L/R 列比较
        if ch_level(f, i, 0) != f.stage_levels_l[i] or ch_level(f, i, 1) != f.stage_levels_r[i]:
            oklr = False
            print(f"      stage {i}: {ch_level(f, i, 0)} vs {f.stage_levels_l[i]}; "
                  f"{ch_level(f, i, 1)} vs {f.stage_levels_r[i]}")
    check(oklr, "stage_ch[*][0]/[1] == stage_levels_l/r（stereo 非 GR 槽逐位一致）")
    okm = all(ch_level(f, i, c) == -120.0 for i in range(STAGE_MAX) for c in range(2, 8))
    check(okm, "stage_ch[*][2..7] == -120（MC 残留不泄漏进 stereo 帧）")

# ---------------------------------------------------------------- [8] 矩阵模式
print("=== [8] 矩阵模式（mode=0，默认值）per-channel 诚实性 ===")
# 第三轮 owner 裁定（2026-12-29）：矩阵模式恒走矩阵下混→上混，真多声道源
# 不再自动切离散（L-9 流级粘滞已撤销）；离散只由 mode=1 决定。分三段验证：
#   [8a] 真多声道源 + mode=0 → 矩阵折叠/上混系数写实（非离散）；
#   [8b] 纯 FL/FR 源 → 矩阵链，默认 upmix_fill=0 源活动门控不铺幻象；
#   [8c] 纯 FL/FR 源 + upmix_fill=1 → 矩阵上混回填，C/环绕按系数写实。
assert set_i32(h, "channels.count", 8) == 0
assert set_i32(h, "channels.mode", 0) == 0
feed(h, 8, amps8, blocks=8)
f = read_last_frame(h)
check(f is not None, "viz 帧可读")
if f:
    check(f.channel_count == 8, "channel_count == 8（设备真实声道数）",
          f"got {f.channel_count}")
    kS = 0.70710678
    n_mx = 0.63245553
    l_mx = amps8[0] + kS * (amps8[2] + amps8[4] + amps8[6])
    r_mx = amps8[1] + kS * (amps8[2] + amps8[5] + amps8[7])
    want_mx = [
        db(l_mx * n_mx), db(r_mx * n_mx),
        db((l_mx + r_mx) * kS * n_mx), db(amps8[3]),
        db(l_mx * kS * n_mx), db(r_mx * kS * n_mx),
        db(l_mx * kS * n_mx), db(r_mx * kS * n_mx),
    ]
    okmc = all(abs(f.channel_levels[c] - want_mx[c]) <= TOL for c in range(8))
    check(okmc, "mode=0 真多声道源走矩阵折叠/上混：channel_levels == 系数预期",
          f"got {[round(f.channel_levels[c], 2) for c in range(8)]} want {[round(x, 2) for x in want_mx]}")
    check(abs(f.channel_levels[4] - db(amps8[4])) > 1.0,
          "mode=0 真多声道源不自动离散（SL 不等于原输入幅值）",
          f"got {f.channel_levels[4]:.2f} input {db(amps8[4]):.2f}")
    okst = all(abs(ch_level(f, 13, c) - db(amps8[c])) <= TOL for c in range(2, 8))
    check(okst, "stage_ch[13][2..7] == 输入幅值（r47 S5 链首全宽计量）")
    ok12 = all(abs(ch_level(f, 12, c) - db(amps8[c])) <= TOL for c in range(2, 8))
    check(ok12, "stage_ch[12][2..7] == 输入幅值（r47 S5 链首全宽计量）")
    okchain = all(ch_level(f, 15, c) == -120.0 for c in range(2, 8))
    check(okchain, "stage_ch[15][2..7] == -120（矩阵立体声链作用域，不自动离散）")
    check(abs(ch_level(f, 13, 0) - f.stage_levels_l[13]) < 1e-6 and
          abs(ch_level(f, 13, 1) - f.stage_levels_r[13]) < 1e-6,
          "stage_ch[13][0]/[1] == stage_levels_l/r[13]")

# [8b] 纯 FL/FR 立体声源：矩阵链 + 默认 upmix_fill=0 源活动门控
h2 = new_engine()
silence_all(h2)
assert set_i32(h2, "channels.count", 8) == 0
assert set_i32(h2, "channels.mode", 0) == 0
st_amps = [0.5, 0.25, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
feed(h2, 8, st_amps, blocks=8)
f2 = read_last_frame(h2)
check(f2 is not None, "viz 帧可读（纯 FL/FR 矩阵）")
if f2:
    n_mx = 0.63245553
    check(abs(f2.channel_levels[0] - db(st_amps[0] * n_mx)) <= TOL and
          abs(f2.channel_levels[1] - db(st_amps[1] * n_mx)) <= TOL,
          "矩阵模式纯 FL/FR：channel_levels[0]/[1] == 输入幅值×固定能量归一",
          f"got {f2.channel_levels[0]:.2f}/{f2.channel_levels[1]:.2f}")
    check(all(f2.channel_levels[c] == -120.0 for c in range(2, 8)),
          "矩阵模式纯 FL/FR + 默认门控：channel_levels[2..7] == -120（不铺幻象）")
    okchain2 = all(ch_level(f2, 15, c) == -120.0 for c in range(2, 8))
    check(okchain2, "stage_ch[15][2..7] == -120（矩阵立体声链作用域，诚实）")
lib.auradsp_destroy(h2)

# [8c] 纯 FL/FR + upmix_fill=1：矩阵上混回填按系数写实
h3 = new_engine()
silence_all(h3)
assert set_i32(h3, "channels.count", 8) == 0
assert set_i32(h3, "channels.mode", 0) == 0
assert set_i32(h3, "channels.upmix_fill", 1) == 0
feed(h3, 8, st_amps, blocks=8)
f3 = read_last_frame(h3)
check(f3 is not None, "viz 帧可读（矩阵 upmix_fill=1）")
if f3:
    kS = 0.70710678
    n_mx = 0.63245553
    exp_c = db((st_amps[0] + st_amps[1]) * kS * n_mx)
    check(abs(f3.channel_levels[2] - exp_c) <= 1.0,
          "channel_levels[2]（C 矩阵回填）== 矩阵系数×固定能量归一预期",
          f"got {f3.channel_levels[2]:.2f} want {exp_c:.2f}")
    check(abs(f3.channel_levels[3] - (-120.0)) < 1e-6,
          "channel_levels[3]（LFE 无源）== -120",
          f"got {f3.channel_levels[3]:.2f}")
    oknz = all(f3.channel_levels[c] != -120.0 for c in range(4, 8))
    check(oknz, "channel_levels[4..7] 非 -120（上混回填写实）")
    okchain3 = all(ch_level(f3, 15, c) == -120.0 for c in range(2, 8))
    check(okchain3, "stage_ch[15][2..7] == -120（矩阵立体声链作用域，诚实）")
lib.auradsp_destroy(h3)

lib.auradsp_destroy(h)

# ---------------------------------------------------------------- 汇总
print()
if FAILURES:
    print(f"FAILED: {len(FAILURES)} 项未过")
    for x in FAILURES:
        print(f"  - {x}")
    sys.exit(1)
print("ALL PASS: 多声道电平 Phase B 遥测验收全部通过")
