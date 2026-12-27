#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_limiter_final_gate.py — ADR-010「限幅器是链尾最后一道门」不变量门禁。

背景（D-1，2026-10-31 用户裁定）：
    内置信号链里，总输出增益（post.gain）与逐声道 trim（post.gain.cN）
    必须排在限幅器**之前**——限幅器是链尾最后一道门，负责兜住所有会抬电平的环节。
    推论：限幅器开启时，把 post.gain 往上推不会让最终输出超过限幅门限
    （表现为 GR 上升而不是电平上升）；限幅器关闭时 post.gain 才是纯输出增益。

本门禁覆盖四条路径（post gain 的两套实现 + 三条调度分支）：
    [1] 立体声     process_stereo_chain（post gain 在 vendor stage_output 内）
    [2] 矩阵混音   mx_downmix → process_stereo_chain → mx_upmix
    [3] 双耳空间   spatial_binaural_process → process_stereo_chain
    [4] 离散多声道 process_multichannel_chain（post_gain_process_mc）

判据（每条路径都跑 A/B 两组）：
    A. 限幅器 ON  + post.gain=+12dB + threshold=-6dBFS → 输出峰值 ≤ 门限
       （证明限幅器在 post gain 之后，确实兜住了）
    B. 限幅器 OFF + 同样 post.gain                    → 输出峰值显著高于门限
       （反向验证：若 post gain 被排到限幅器之后，A 必然失败而 B 仍然成立
        → 门禁非空转。若哪天有人把 post gain 挪到限幅器之后，A 会转红。）

对照组（立体声 / 离散多声道额外做精确比例核对）：
    C. 限幅器 OFF 时输出峰值 == 输入峰值 × 10^(post.gain/20)（误差 < 0.1 dB）
    D. 限幅器 ON 时 gr.limiter > 0（限幅器确实动手了，不是直通）

[7] 补遗（2026-12-19，c9e1ba62 回归；RV27 ENG-08 归一后系数 0.4472）：
    矩阵路径的中置由上混按 C=0.4472×(L+R) 回填，链尾限幅器须按「本块是否
    回填中置」做上混感知检波——回填时中置 ≤ 门限（P1：源中置有源 / 保持窗内 /
    upmix_fill=1 / 重新出现的瞬态）；不回填时 L/R 与立体声路径同一检波结果、
    不得多压（P2）。

门禁不变量本身此前**只写在代码注释里，无任何测试执行**——与本仓反复出现的
「契约写在标志/注释里但无人执行」同型（见 10-28 预设系统复检 P1）。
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

SR = 48000.0
BLOCK = 512

IN_AMP = 0.2          # 稳态直流（比正弦更可控：ISP 真峰检波对常量无过冲）
POST_DB = 12.0        # 总输出增益上推
THRESH_DB = -6.0      # 限幅门限（dBFS）
CEILING = 10.0 ** (THRESH_DB / 20.0)          # 0.501187
BOOSTED = IN_AMP * 10.0 ** (POST_DB / 20.0)  # 0.796215
MX_NORM = 0.63245553                         # 上混固定能量归一 1/sqrt(2.5)

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


if not os.path.exists(DLL):
    print("SKIP（auradsp_engine.dll 不存在：%s）" % DLL)
    sys.exit(2)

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


def i32(v):
    return ctypes.c_int32(v)


def f32(v):
    return ctypes.c_float(v)


class Engine:
    def __init__(self, sr=SR, block=BLOCK):
        self.sr = sr
        self.block = block
        self.h = dll.auradsp_create(ctypes.c_float(sr), block)
        assert self.h, "engine create failed"

    def close(self):
        if self.h:
            dll.auradsp_destroy(self.h)
            self.h = None

    def set_i(self, pid, v):
        return dll.auradsp_set_param(self.h, pid.encode(), ctypes.byref(i32(v)), 4)

    def set_f(self, pid, v):
        return dll.auradsp_set_param(self.h, pid.encode(), ctypes.byref(f32(v)), 4)

    def get_f(self, pid):
        v = f32(0)
        rc = dll.auradsp_get_param(self.h, pid.encode(), ctypes.byref(v), 4)
        if rc != 0:
            raise AssertionError(f"get_param {pid!r} rc={rc}")  # TST1-28
        return rc, v.value

    def process(self, in_data, frames, ch):
        in_arr = (ctypes.c_float * (frames * ch))(*in_data)
        out_arr = (ctypes.c_float * (frames * ch))()
        dll.auradsp_process(self.h, in_arr, out_arr, frames)
        return list(out_arr)


def dc_signal(frames, ch, amp=IN_AMP):
    return [amp] * (frames * ch)


def peak_of(data):
    return max(abs(x) for x in data) if data else 0.0


def db(x):
    return 20.0 * math.log10(max(1e-12, x))


def settle_and_measure(e, sig, frames, ch, blocks=14):
    """跑若干块让 10ms post_gain 平滑器收敛，返回最后一块的峰值。"""
    out = None
    for _ in range(blocks):
        out = e.process(sig, frames, ch)
    return peak_of(out), out


def run_path(label, ch, mode, binaural=False, exact_ratio=False, amp=IN_AMP):
    """跑一条路径的两组对照，返回 (peak_on, peak_off, gr_db)。"""
    print("\n--- %s（ch=%d, mode=%d, binaural=%s） ---" % (label, ch, mode, binaural))

    # ---- B 组：限幅器关闭（post gain 为纯输出增益） ----
    e = Engine()
    if ch > 2:
        e.set_i("channels.count", ch)
        e.set_i("channels.mode", mode)
    if binaural:
        e.set_i("spatial.enable", 1)
        e.set_i("spatial.binaural", 1)
    e.set_i("limiter.enable", 0)
    e.set_f("post.gain", POST_DB)
    sig = dc_signal(BLOCK, ch, amp)
    peak_off, _ = settle_and_measure(e, sig, BLOCK, ch)
    e.close()

    # ---- A 组：限幅器开启 ----
    e = Engine()
    if ch > 2:
        e.set_i("channels.count", ch)
        e.set_i("channels.mode", mode)
    if binaural:
        e.set_i("spatial.enable", 1)
        e.set_i("spatial.binaural", 1)
    e.set_i("limiter.enable", 1)
    e.set_f("limiter.threshold", THRESH_DB)
    e.set_f("post.gain", POST_DB)
    sig = dc_signal(BLOCK, ch, amp)
    peak_on, _ = settle_and_measure(e, sig, BLOCK, ch)
    rc, gr = e.get_f("gr.limiter")
    e.close()

    # A：限幅器 ON 时输出峰值必须被门限兜住
    check("%s: 限幅器 ON 时输出峰值 ≤ 门限 (%.4f ≤ %.4f)" % (label, peak_on, CEILING),
          peak_on <= CEILING * 1.02,
          "peak_on=%.6f, ceiling=%.6f" % (peak_on, CEILING))

    # A'：限幅器 ON 时不得远低于门限（否则说明限幅器没在工作 = 空转）
    check("%s: 限幅器 ON 时输出确实被压到门限附近 (≥ 门限×0.85)" % label,
          peak_on >= CEILING * 0.85,
          "peak_on=%.6f, ceiling=%.6f" % (peak_on, CEILING))

    # B（反向验证）：限幅器 OFF 时必须显著超过门限，否则 A 组无意义
    check("%s: 限幅器 OFF 时输出显著超过门限 (%.4f > %.4f)" %
          (label, peak_off, CEILING),
          peak_off > CEILING * 1.25,
          "peak_off=%.6f, ceiling=%.6f" % (peak_off, CEILING))

    if exact_ratio:
        expected = amp * 10.0 ** (POST_DB / 20.0)
        err = abs(db(peak_off) - db(expected))
        check("%s: 限幅器 OFF 时 post gain 精确生效 (%.4f dB ≈ %.4f dB)" %
              (label, db(peak_off), db(expected)),
              err < 0.1, "err=%.4f dB" % err)

        check("%s: 限幅器 ON 时 gr.limiter > 0 (限幅器确实动手)" % label,
              rc == 0 and gr > 0.5, "gr=%.3f dB, rc=%d" % (gr, rc))

    print("    实测：peak_on=%.6f  peak_off=%.6f  gr=%.3f dB  (ceiling=%.6f)" %
          (peak_on, peak_off, gr, CEILING))
    return peak_on, peak_off, gr


print("=== ADR-010 不变量：post gain 在限幅器之前，限幅器是链尾最后一道门 ===")
print("参数：输入 %.3f 恒定直流, post.gain=+%.1f dB, limiter.threshold=%.1f dBFS"
      % (IN_AMP, POST_DB, THRESH_DB))
print("门限 = %.6f ；限幅关闭时理论输出 = %.6f" % (CEILING, BOOSTED))

# [1] 立体声（post gain 在 vendor stage_output 内）
run_path("立体声", 2, 0, exact_ratio=True)

# [4] 离散多声道（post_gain_process_mc）
run_path("离散多声道 8ch", 8, 1, exact_ratio=True)

# [2] 矩阵混音（下混 → 立体声链 → 上混）
run_path("矩阵混音 6ch", 6, 0, amp=0.5)

# [3] 双耳空间（HRTF 渲染 → 立体声链）
run_path("双耳空间 6ch", 6, 0, binaural=True, amp=0.5)


print("\n=== [5] 逐声道 trim 同样排在限幅器之前（多声道路径） ===")
e = Engine()
e.set_i("channels.count", 8)
e.set_i("channels.mode", 1)
e.set_i("limiter.enable", 1)
e.set_f("limiter.threshold", THRESH_DB)
e.set_f("post.gain", POST_DB)
e.set_f("post.gain.c3", 6.0)   # LFE 额外 +6dB
sig = dc_signal(BLOCK, 8)
peak_on, _ = settle_and_measure(e, sig, BLOCK, 8)
e.close()
check("LFE trim(+6dB) 后仍被限幅门限兜住 (%.4f ≤ %.4f)" % (peak_on, CEILING),
      peak_on <= CEILING * 1.02, "peak_on=%.6f" % peak_on)


print("\n=== [6] 限幅门限本身生效（无 post gain 时输出不得超过门限） ===")
e = Engine()
e.set_i("limiter.enable", 1)
e.set_f("limiter.threshold", THRESH_DB)
e.set_f("post.gain", 0.0)
sig = dc_signal(BLOCK, 2, 0.8)   # 输入本身就超门限
peak_on, _ = settle_and_measure(e, sig, BLOCK, 2)
e.close()
check("输入超门限时输出被压到门限 (%.4f ≤ %.4f)" % (peak_on, CEILING),
      peak_on <= CEILING * 1.02, "peak_on=%.6f" % peak_on)


# ===========================================================================
# [7] ADR-010 补遗（2026-12-19）：矩阵路径的上混感知检波
#
# 回归背景：c9e1ba62 把中置回填定成 C = 0.7071×(L+R)，而矩阵路径只对下混
# 立体声 L/R 做真峰限幅——L/R 各自刚好压到门限时，上混出来的中置仍到门限的
# 1.414 倍（上方 [2] 因此常红，实测 0.698 > 0.501：限幅器不再是链尾最后一道门）。
# RV27 ENG-08 起上混全部输出乘固定能量归一 n=1/sqrt(2.5)，中置系数变为
# 0.4472×(L+R)：全掩码下 L/R 压到门限后中置为 0.894× 门限；部分掩码未选侧
# 真直通时中置仍可越限，故保留上混感知检波（center_follows）。
#
# 两条方向相反的性质都要钉住：
#   P1 中置会回填（源中置有源 / 保持窗内 / upmix_fill=1 / 重新出现的瞬态）
#      → 中置 ≤ 门限；
#   P2 中置不回填（纯立体声内容走矩阵）→ L/R 与立体声路径同一套检波结果，
#      不得因「也许要回填」而多压（否则 5.1 容器里的立体声比 2.0 输出小 3dB）。
#
# 布局：FL FR C LFE SL SR（WAVEFORMATEX 序）；upmix_fill 出厂默认 0（源活动门控）。
# ===========================================================================
CH_FL, CH_FR, CH_C, CH_LFE, CH_SL, CH_SR = range(6)
MX_AMP = 0.5
SETTLE = 14
CENTER_ON = [MX_AMP, MX_AMP, MX_AMP, 0.0, 0.0, 0.0]
CENTER_OFF = [MX_AMP, MX_AMP, 0.0, 0.0, 0.0, 0.0]
ASYM_ON = [0.5, 0.2, 0.5, 0.0, 0.0, 0.0]
ASYM_OFF = [0.5, 0.2, 0.0, 0.0, 0.0, 0.0]
LINK_NAME = {1: "联动", 0: "独立增益"}


def interleave(amps, frames=BLOCK):
    """逐帧交织各声道恒定直流（dc_signal 只能全声道同幅）。"""
    return [a for _ in range(frames) for a in amps]


def chan_peaks(out, ch, frames=BLOCK):
    """逐声道峰值（out 为 frames×ch 交织）。"""
    return [max(abs(out[i * ch + c]) for i in range(frames)) for c in range(ch)]


def run_limited(block_amps, ch, link=1, fill=None, mask=None, lookahead=None):
    """限幅器 ON + post.gain=+POST_DB；逐块喂入 block_amps（每项 = 一个块的
    各声道幅度），返回每块的逐声道峰值。ch>2 走矩阵路径（channels.mode=0）。"""
    e = Engine()
    if ch > 2:
        assert e.set_i("channels.count", ch) == 0
        assert e.set_i("channels.mode", 0) == 0
    assert e.set_i("limiter.link", link) == 0
    if fill is not None:
        assert e.set_i("channels.upmix_fill", fill) == 0
    if mask is not None:
        assert e.set_i("limiter.channels", mask) == 0
    if lookahead is not None:
        assert e.set_i("limiter.lookahead", lookahead) == 0
    assert e.set_i("limiter.enable", 1) == 0
    assert e.set_f("limiter.threshold", THRESH_DB) == 0
    assert e.set_f("post.gain", POST_DB) == 0
    res = []
    for amps in block_amps:
        out = e.process(interleave(amps), BLOCK, ch)
        res.append(chan_peaks(out, ch))
    e.close()
    return res


def run_limited_center_peaks(block_amps, ch, link=1, fill=1, mask=0xFF,
                             lookahead=1):
    """逐块返回上混中置 |0.4472*(FL+FR)| 的样点峰值（用于瞬态硬钳验证）。"""
    e = Engine()
    if ch > 2:
        assert e.set_i("channels.count", ch) == 0
        assert e.set_i("channels.mode", 0) == 0
    assert e.set_i("limiter.link", link) == 0
    assert e.set_i("channels.upmix_fill", fill) == 0
    assert e.set_i("limiter.channels", mask) == 0
    assert e.set_i("limiter.lookahead", lookahead) == 0
    assert e.set_i("limiter.enable", 1) == 0
    assert e.set_f("limiter.threshold", THRESH_DB) == 0
    assert e.set_f("post.gain", POST_DB) == 0
    res = []
    for amps in block_amps:
        out = e.process(interleave(amps), BLOCK, ch)
        cpeak = max(abs((out[i * ch + CH_FL] + out[i * ch + CH_FR]) *
                        math.sqrt(0.5) * 0.63245553) for i in range(BLOCK))
        res.append(cpeak)
    e.close()
    return res


def same_path(label, mx, st):
    """矩阵路径的 FL/FR 除以固定能量归一后与立体声路径基准逐路比对
    （同一路信号、同一套检波，差值应只在浮点尾数；判据 < 0.05 dB）。"""
    mx_l = mx[CH_FL] / MX_NORM
    mx_r = mx[CH_FR] / MX_NORM
    err_l = abs(db(mx_l) - db(st[0]))
    err_r = abs(db(mx_r) - db(st[1]))
    check("%s：FL/FR 归一还原后与立体声路径同一检波结果 (ΔL=%.3f dB, ΔR=%.3f dB < 0.05)" %
          (label, err_l, err_r),
          err_l < 0.05 and err_r < 0.05,
          "matrix FL/FR=%.6f/%.6f (÷n=%.6f/%.6f), stereo=%.6f/%.6f" %
          (mx[CH_FL], mx[CH_FR], mx_l, mx_r, st[0], st[1]))


def center_bounded(label, mx, min_ratio=0.85):
    """回填的中置必须被门限兜住，且确实被压到门限附近（不是没回填）。
    联动模式下较安静一侧被同增益过压，归一后中置会低于门限×0.85，
    由调用方按输入比例传入更低的 min_ratio。"""
    c = mx[CH_C]
    check("%s：回填的中置 ≤ 门限 (%.6f ≤ %.6f)" % (label, c, CEILING),
          c <= CEILING * 1.02, "C=%.6f" % c)
    check("%s：中置确实被压到门限附近 (≥ 门限×%.2f)" % (label, min_ratio),
          c >= CEILING * min_ratio, "C=%.6f" % c)


print("\n=== [7] ADR-010 补遗：矩阵路径上混感知检波（中置回填 vs 不回填） ===")

# ---- P2：中置不回填 → 与立体声路径同路，不得多压 ----
stereo_ref = run_limited([CENTER_OFF[:2]] * SETTLE, 2)[-1]
mx_off = run_limited([CENTER_OFF] * SETTLE, 6)[-1]
print("    立体声基准 FL/FR=%.6f/%.6f；矩阵·中置无源 FL/FR=%.6f/%.6f C=%.6f" %
      (stereo_ref[0], stereo_ref[1], mx_off[CH_FL], mx_off[CH_FR], mx_off[CH_C]))
check("[P2] 矩阵·中置无源：源活动门控下中置不回填 (C == 0)",
      mx_off[CH_C] == 0.0, "C=%.6f" % mx_off[CH_C])
same_path("[P2] 矩阵·中置无源", mx_off, stereo_ref)
check("[P2] 矩阵·中置无源：FL/FR 归一还原后仍被压到门限附近 (≥ 门限×0.85)",
      mx_off[CH_FL] / MX_NORM >= CEILING * 0.85 and
      mx_off[CH_FR] / MX_NORM >= CEILING * 0.85,
      "FL/FR=%.6f/%.6f (÷n=%.6f/%.6f)" %
      (mx_off[CH_FL], mx_off[CH_FR],
       mx_off[CH_FL] / MX_NORM, mx_off[CH_FR] / MX_NORM))

for link in (1, 0):
    tag = LINK_NAME[link]
    same_path("[P2] 矩阵·中置无源·L≠R·%s" % tag,
              run_limited([ASYM_OFF] * SETTLE, 6, link=link)[-1],
              run_limited([ASYM_OFF[:2]] * SETTLE, 2, link=link)[-1])

# ---- P1：中置回填 → 中置 ≤ 门限 ----
# RV22-TST-01 / Phase 0：FL/FR 外有源即真多声道粘滞离散链，矩阵路径的
# 中置回填只剩 upmix_fill=1 可达（源活动门控的「中置有源」前提已不存在）。
# CENTER_ON 现在测的是离散链逐声道限幅，标签按实改。
center_bounded("[P1] 离散·中置有源", run_limited([CENTER_ON] * SETTLE, 6)[-1])
center_bounded("[P1] 离散·中置有源·独立增益",
               run_limited([CENTER_ON] * SETTLE, 6, link=0)[-1])
for link in (1, 0):
    center_bounded("[P1] 离散·中置有源·L≠R·%s" % LINK_NAME[link],
                   run_limited([ASYM_ON] * SETTLE, 6, link=link)[-1])
# 矩阵回填覆盖：fill=1 × 联动/独立 × 对称/不对称
for link in (1, 0):
    center_bounded("[P1] 矩阵·upmix_fill=1·%s" % LINK_NAME[link],
                   run_limited([CENTER_OFF] * SETTLE, 6, link=link, fill=1)[-1])
    center_bounded("[P1] 矩阵·upmix_fill=1·L≠R·%s" % LINK_NAME[link],
                   run_limited([ASYM_OFF] * SETTLE, 6, link=link, fill=1)[-1],
                   min_ratio=0.6 if link == 1 else 0.85)

mx_fill = run_limited([CENTER_OFF] * SETTLE, 6, fill=1)[-1]
check("[P1] 矩阵·upmix_fill=1·中置无源：前提——无条件回填生效 (C > 0)",
      mx_fill[CH_C] > 0.0, "C=%.6f" % mx_fill[CH_C])
center_bounded("[P1] 矩阵·upmix_fill=1·中置无源", mx_fill)

# ---- 粘滞离散：中置 有源 → 无源 → 重新出现（Phase 0）----
# 真多声道一旦检出粘滞离散链：中置转无源后不回矩阵回填，C 恒 0；
# 重新出现仍走离散逐声道限幅。
OFF_BLOCKS = 70
seq = run_limited([CENTER_ON] * SETTLE + [CENTER_OFF] * OFF_BLOCKS +
                  [CENTER_ON] * SETTLE, 6)
tr = seq[SETTLE:SETTLE + OFF_BLOCKS]
tr_c = [m[CH_C] for m in tr]
re_on = seq[SETTLE + OFF_BLOCKS:]
print("    转无源：max C=%.6f；末块 FL/FR=%.6f/%.6f" %
      (max(tr_c), tr[-1][CH_FL], tr[-1][CH_FR]))
print("    重新出现：max C=%.6f（首块 C=%.6f）" %
      (max(m[CH_C] for m in re_on), re_on[0][CH_C]))

check("[P1] 离散粘滞·中置转无源：C 恒 0（不回矩阵回填）",
      all(v == 0.0 for v in tr_c), "max C=%.6f" % max(tr_c))
check("[P2] 离散粘滞·中置转无源：FL/FR 仍压到门限附近 (≥ 门限×0.85)",
      tr[-1][CH_FL] >= CEILING * 0.85 and tr[-1][CH_FR] >= CEILING * 0.85,
      "FL/FR=%.6f/%.6f" % (tr[-1][CH_FL], tr[-1][CH_FR]))
check("[P1] 离散粘滞·中置重新出现：瞬态各块中置 ≤ 门限",
      all(m[CH_C] <= CEILING * 1.02 for m in re_on),
      "max C=%.6f" % max(m[CH_C] for m in re_on))


# ===========================================================================
# [8] RV22 A-07 / RV27 B-03：部分掩码与前瞻平滑下的中置保护
#
# RV27-B-03 owner 裁定（2026-12-27）：中置补偿与联合硬钳只压已选侧
# （mask 内），未选侧按 R-02 保持真直通、绝不缩放。因此单侧掩码且未选侧
# 单独超限时，中置仍可能越限——这是 R-02 真直通的已知边界，不再用缩放
# 未选侧来掩盖。前瞻平滑滞后时，已选侧仍由联合硬钳兜住。
# ===========================================================================
print("\n=== [8] RV22 A-07 / RV27 B-03：部分掩码与前瞻平滑下的中置保护 ===")

for lookahead in (0, 1):
    for link in (1, 0):
        for mask in (1, 2):
            tag = "mask=%d·%s·%s" % (
                mask, LINK_NAME[link], "前瞻" if lookahead else "零延迟")
            mx = run_limited([CENTER_OFF] * SETTLE, 6, link=link, fill=1,
                             mask=mask, lookahead=lookahead)[-1]
            sel = CH_FL if mask == 1 else CH_FR
            unsel = CH_FR if mask == 1 else CH_FL
            check("[B-03] 部分掩码·%s：已选侧 ≤ 门限 (%.6f ≤ %.6f)" %
                  (tag, mx[sel], CEILING),
                  mx[sel] <= CEILING * 1.02,
                  "sel=%.6f" % mx[sel])
            check("[B-03/R-02] 部分掩码·%s：未选侧真直通 (> 门限×1.25)" % tag,
                  mx[unsel] > CEILING * 1.25,
                  "unsel=%.6f, ceiling=%.6f" % (mx[unsel], CEILING))

# 前瞻阶跃瞬态：先低电平（仅 L/R 有源，保持矩阵路径不触发真多声道粘滞）
# 让 post.gain 平滑器收敛，再突然大幅超载——限幅器入口是真阶跃，平滑
# 起音滞后时联合硬钳必须兜住已选侧（无联合硬钳时已选侧各自硬钳到门限，
# 归一后中置为 0.894×门限；部分掩码未选侧按 R-02 真直通，不参与中置保护）。
STEP_AMP = 5.0
STEP_SEQ = [[0.01, 0.01, 0.0, 0.0, 0.0, 0.0]] * 4 + \
           [[STEP_AMP, STEP_AMP, 0.0, 0.0, 0.0, 0.0]] * 4
for link in (1, 0):
    peaks = run_limited_center_peaks(STEP_SEQ, 6, link=link, fill=1,
                                     mask=0xFF, lookahead=1)
    check("[A-07] 前瞻阶跃瞬态·%s：逐块中置峰值 ≤ 门限 (max=%.6f)" %
          (LINK_NAME[link], max(peaks)),
          max(peaks) <= CEILING * 1.02,
          "peaks=%s" % ["%.4f" % p for p in peaks])

for mask in (1, 2):
    seq = run_limited(STEP_SEQ, 6, link=0, fill=1, mask=mask, lookahead=1)
    mx = seq[-1]
    sel = CH_FL if mask == 1 else CH_FR
    unsel = CH_FR if mask == 1 else CH_FL
    check("[B-03] 前瞻阶跃瞬态·mask=%d：已选侧 ≤ 门限 (%.6f ≤ %.6f)" %
          (mask, mx[sel], CEILING),
          mx[sel] <= CEILING * 1.02,
          "sel=%.6f" % mx[sel])
    check("[B-03/R-02] 前瞻阶跃瞬态·mask=%d：未选侧真直通 (> 门限×1.25)" % mask,
          mx[unsel] > CEILING * 1.25,
          "unsel=%.6f, ceiling=%.6f" % (mx[unsel], CEILING))

# R-02 回归：中置不回填时，mask 外声道仍真直通（不得被单声道门限硬钳）
for lookahead in (0, 1):
    mx = run_limited([CENTER_OFF] * SETTLE, 6, link=0, fill=0, mask=1,
                     lookahead=lookahead)[-1]
    check("[A-07/R-02] 矩阵·中置不回填·mask=1·%s：未选侧 FR 真直通 (> 门限)" %
          ("前瞻" if lookahead else "零延迟"),
          mx[CH_FR] > CEILING * 1.25,
          "FR=%.6f, ceiling=%.6f" % (mx[CH_FR], CEILING))


if FAIL:
    print("\nFAIL: %d 项断言未通过" % len(FAIL))
    for f in FAIL:
        print("  - " + f)
    sys.exit(1)
print("\nlimiter_final_gate: all checks passed")
sys.exit(0)
