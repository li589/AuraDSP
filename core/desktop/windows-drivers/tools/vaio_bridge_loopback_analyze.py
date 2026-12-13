#!/usr/bin/env python3
# vaio_bridge_loopback_analyze.py — 环回录制的频谱判读（配套
# vaio_bridge_loopback_check.cpp 的 .raw 输出）。
#
# 判读口径（第十七轮定型）：探针送的是幅值 0.5 的纯正弦，落点录回后——
#   纯净：目标频点分量 ≈ 0.5、ac1（一阶自相关）贴近其理论上限、谐波点接近 0；
#   被破坏：目标分量塌陷、高频谐波簇（如 11k/19k）冒头、ac1 转负、
#           相邻采样最大跳变接近满幅。
#
# ac1 的理论上限（2026-12-13 复核 C4/B7 判据时确认）：ac1 是滞后一个采样
# 的归一化自相关 R(1)/R(0)，纯正弦恒等于 cos(2πf/fs)——1000Hz@48k 是
# 0.99145、440Hz@48k 是 0.99834，随频率变、与「干净不干净」无关。拿固定
# 阈值（如 ≥0.999）卡 1 kHz 在定义上就不可达；要比就比 ac1_theory。另：
# 白噪声把 ac1 拉低的量约为 -10^(THD+N/10)（-80dB 时是 1e-8），ac1 分辨
# 不出 THD+N 量级的劣化——保真度判据看 thdn。
#
# THD+N / THD（2026-12-13 补，正弦扣除法，纯 stdlib）：信号按 1024 样本
# 分块，每块最小二乘拟合「直流 + 基波」后扣除，残差 RMS / 基波 RMS 即
# THD+N；残差里 2 次及以上谐波的功率和另计为 THD（其测量底噪约比
# THD+N 低 14 dB：每块 1024 样本、最多约 23 次谐波，白噪声会漏进各
# 谐波格）。拟合频率先由相邻块基波复振幅的相位推进估出实际频偏
# 再重拟合，ppm 级频偏不会漏进残差。--self-test 用已知失真的合成信号
# 与字节序颠倒（白噪声指纹）的反向对照钉住口径。
# 本脚本只做数值判读，不下结论；结论要结合录制场次的上下文（见第十七轮
# 收口文档里两场脚手架污染的教训）。
#
# 用法：
#   python vaio_bridge_loopback_analyze.py <raw文件> [--rate 48000] [--ch 2]
#       [--freq 1000] [--windows 0.5-3,4-8] [--buckets 60]
#   python vaio_bridge_loopback_analyze.py --self-test
#   --windows  逗号分隔的秒区间，逐窗打印细判；
#   --buckets  把前 N 秒按 1 秒打印 RMS 总览（找声音何时出现/消失）；
#   --self-test  不读文件，跑口径自检（退出码 0 = 全过）。
import argparse
import cmath
import math
import struct
import sys


def goertzel(data, freq, rate):
    w = 2 * math.pi * freq / rate
    coeff = 2 * math.cos(w)
    s1 = s2 = 0.0
    for x in data:
        s0 = x + coeff * s1 - s2
        s2, s1 = s1, s0
    power = s1 * s1 + s2 * s2 - coeff * s1 * s2
    return math.sqrt(max(power, 0.0)) / len(data) * 2


FIT_BLOCK = 1024                 # 正弦扣除法的分块长度（样本）
_HARM_NYQUIST_FRACTION = 0.49    # 谐波只算到 fs 的 49% 以内


def _solve3(m, rhs):
    """3x3 线性方程组（列主元高斯消元）；奇异返回 None。"""
    a = [list(m[i]) + [rhs[i]] for i in range(3)]
    for col in range(3):
        p = max(range(col, 3), key=lambda r: abs(a[r][col]))
        if abs(a[p][col]) < 1e-300:
            return None
        a[col], a[p] = a[p], a[col]
        pv = a[col][col]
        for r in range(3):
            if r != col:
                f = a[r][col] / pv
                for c in range(col, 4):
                    a[r][c] -= f * a[col][c]
    return [a[i][3] / a[i][i] for i in range(3)]


def _gram_inverse(w, n):
    """基 [cos(wn), sin(wn), 1] 在 n 个样本上的基向量与 Gram 矩阵之逆。"""
    cosb, sinb = [], []
    cc = cs = ss = c1 = s1 = 0.0
    for i in range(n):
        c, s = math.cos(w * i), math.sin(w * i)
        cosb.append(c)
        sinb.append(s)
        cc += c * c
        cs += c * s
        ss += s * s
        c1 += c
        s1 += s
    m = [[cc, cs, c1], [cs, ss, s1], [c1, s1, float(n)]]
    cols = [_solve3(m, [1.0 if i == j else 0.0 for i in range(3)]) for j in range(3)]
    if any(c is None for c in cols):
        return None, None, None
    return cosb, sinb, [[cols[j][i] for j in range(3)] for i in range(3)]


def _fit_pass(seg, cosb, sinb, inv, nb, n):
    """逐块最小二乘拟合 a·cos + b·sin + d，返回每块系数与残差块。"""
    fsum = math.fsum
    coefs, resid = [], []
    for bidx in range(nb):
        off = bidx * n
        blk = seg[off:off + n]
        sc = fsum(blk[i] * cosb[i] for i in range(n))
        ss = fsum(blk[i] * sinb[i] for i in range(n))
        s1 = fsum(blk)
        a = inv[0][0] * sc + inv[0][1] * ss + inv[0][2] * s1
        c = inv[1][0] * sc + inv[1][1] * ss + inv[1][2] * s1
        d = inv[2][0] * sc + inv[2][1] * ss + inv[2][2] * s1
        coefs.append((a, c))
        resid.append([blk[i] - a * cosb[i] - c * sinb[i] - d for i in range(n)])
    return coefs, resid


def distortion_stats(seg, rate, freq):
    """正弦扣除法的 THD+N / THD（dB，相对基波）与基波振幅 fund。"""
    n = min(FIT_BLOCK, len(seg))
    nb = len(seg) // n
    out = {"fund": 0.0, "thd_db": float("inf"), "thdn_db": float("inf"),
           "freq_fit": freq}
    if nb < 2 or freq <= 0 or freq >= rate / 2:
        return out
    f1 = freq
    coefs = resid = None
    for _ in range(2):
        # 第一遍按标称频率拟合，由相邻块基波复振幅的相位推进估出实际
        # 频偏（块时长内偏移不超过半个块周期才无歧义，这里只需应付
        # 重采样/时钟级的 ppm~Hz 级偏差）；第二遍按估出的频率重拟合。
        w = 2 * math.pi * f1 / rate
        cosb, sinb, inv = _gram_inverse(w, n)
        if inv is None:
            return out
        coefs, resid = _fit_pass(seg, cosb, sinb, inv, nb, n)
        acc = 0j
        for bidx in range(nb - 1):
            z0 = complex(coefs[bidx][0], -coefs[bidx][1])
            z1 = complex(coefs[bidx + 1][0], -coefs[bidx + 1][1])
            acc += z0.conjugate() * z1
        rot = complex(math.cos(-w * n), math.sin(-w * n))
        f1 += cmath.phase(acc * rot) * rate / (2 * math.pi * n)
    fund_ms = math.fsum((a * a + c * c) / 2 for a, c in coefs) / nb
    res_ms = math.fsum(math.fsum(r * r for r in rb) for rb in resid) / (nb * n)
    harm_ms = 0.0
    k = 2
    while k * f1 < rate * _HARM_NYQUIST_FRACTION:
        # 各块谐波的均方按块数取平均（与 fund_ms / res_ms 同口径）。
        harm_ms += math.fsum(goertzel(rb, k * f1, rate) ** 2 for rb in resid) / (2 * nb)
        k += 1
    out["fund"] = math.sqrt(2 * fund_ms)
    out["freq_fit"] = f1
    if fund_ms > 0:
        out["thdn_db"] = 10 * math.log10(res_ms / fund_ms)
        out["thd_db"] = 10 * math.log10(harm_ms / fund_ms) if harm_ms > 0 else float("-inf")
    return out


def window_stats(seg, rate, freq):
    peak = max(abs(x) for x in seg)
    rms = math.sqrt(sum(x * x for x in seg) / len(seg))
    blk = seg[500:4596] if len(seg) > 5096 else seg
    n = min(len(seg) - 1, 20000)
    denom = max(sum(x * x for x in seg[: n + 1]), 1e-12)
    ac1 = sum(seg[i] * seg[i + 1] for i in range(n)) / denom
    step = max(abs(seg[i + 1] - seg[i]) for i in range(min(len(seg) - 1, 50000)))
    st = {
        "peak": peak,
        "rms": rms,
        "target": goertzel(blk, freq, rate),
        "h11k": goertzel(blk, 11000, rate),
        "h19k": goertzel(blk, 19000, rate),
        "ac1": ac1,
        "maxstep": step,
    }
    st.update(distortion_stats(seg, rate, freq))
    # 纯正弦的 ac1 上限（见文件头）；拿实测 ac1 与它比，而不是比固定阈值。
    st["ac1_theory"] = math.cos(2 * math.pi * st["freq_fit"] / rate)
    return st


def _fmt_db(v):
    return "n/a" if math.isinf(v) else f"{v:.1f}dB"


# ---- --self-test：口径自检 ------------------------------------------------


def _lcg_uniform(seed):
    state = seed & 0xFFFFFFFFFFFFFFFF
    while True:
        state = (state * 6364136223846793005 + 1442695040888963407) & 0xFFFFFFFFFFFFFFFF
        yield ((state >> 11) + 0.5) * (1.0 / (1 << 53))


def _gauss(seed):
    """确定性白噪声（Box-Muller），两平台同序列。"""
    u = _lcg_uniform(seed)
    while True:
        a = next(u)
        b = next(u)
        yield math.sqrt(-2 * math.log(1 - a)) * math.cos(2 * math.pi * b)


def _as_recorded(left):
    """按探针落盘格式走一遍：float32 交错立体声，再取左声道（与 main 同路）。"""
    inter = [0.0] * (len(left) * 2)
    inter[0::2] = left
    inter[1::2] = left
    data = struct.pack("<%df" % len(inter), *inter)
    samples = struct.unpack("<%df" % (len(data) // 4), data)
    return list(samples[0::2])


def _byte_swap_int16(seg):
    """int16 高低字节颠倒——白噪声专项定罪的 r∈{1,3} 字节旋转的等效样本变换。"""
    q = [max(-32768, min(32767, int(round(x * 32767)))) for x in seg]
    raw = struct.pack("<%dh" % len(q), *q)
    rot = bytearray(len(raw))
    rot[0::2] = raw[1::2]
    rot[1::2] = raw[0::2]
    return [v / 32768.0 for v in struct.unpack("<%dh" % len(q), bytes(rot))]


def self_test(rate=48000, seconds=2):
    n = rate * seconds
    t = [i / rate for i in range(n)]
    amp = 0.5
    rel = lambda db: 10 ** (db / 20)
    two_pi = 2 * math.pi
    pure = [amp * math.sin(two_pi * 1000.0 * x) for x in t]

    g = _gauss(20261213)
    known = [
        s
        + amp * rel(-80) * math.sin(two_pi * 2000.0 * x + 0.3)
        + amp * rel(-100) * math.sin(two_pi * 3000.0 * x + 1.1)
        + (amp / math.sqrt(2)) * rel(-90) * next(g)
        for s, x in zip(pure, t)
    ]
    # 已知量：THD = 10·log10(1e-8 + 1e-10)；THD+N 再并入 -90dB 的白噪声。
    thd_known = 10 * math.log10(10 ** (-8) + 10 ** (-10))
    thdn_known = 10 * math.log10(10 ** (-8) + 10 ** (-10) + 10 ** (-9))

    cases = [
        ("pure float32 tone", _as_recorded(pure), 1000.0, None),
        ("known THD -79.96 / THD+N -79.59 dB", _as_recorded(known), 1000.0,
         (thd_known, thdn_known)),
        ("exact -80 dB 2nd harmonic (criterion edge)",
         _as_recorded([s + amp * rel(-80) * math.sin(two_pi * 2000.0 * x)
                       for s, x in zip(pure, t)]), 1000.0, (None, -80.0)),
        ("pure + 0.1 DC offset (DC must not count)",
         _as_recorded([s + 0.1 for s in pure]), 1000.0, None),
        ("pure tone at 1000.4 Hz, analyzed as 1000 (freq fit)",
         _as_recorded([amp * math.sin(two_pi * 1000.4 * x) for x in t]), 1000.0, None),
        ("REVERSE: int16 bytes swapped (white-noise fingerprint)",
         _as_recorded(_byte_swap_int16(pure)), 1000.0, None),
    ]

    ok = True

    def check(cond, detail):
        nonlocal ok
        print(("PASS  " if cond else "FAIL  ") + detail)
        ok &= bool(cond)

    for name, seg, freq, expected in cases:
        st = window_stats(seg, rate, freq)
        thd, thdn = st["thd_db"], st["thdn_db"]
        print(f"{name}\n"
              f"      fund={st['fund']:.5f} fit={st['freq_fit']:.4f}Hz "
              f"thdn={_fmt_db(thdn)} thd={_fmt_db(thd)} "
              f"ac1={st['ac1']:.4f} theory={st['ac1_theory']:.4f}")
        if expected is not None:
            e_thd, e_thdn = expected
            if e_thd is not None:
                check(abs(thd - e_thd) <= 0.4, f"      thd within 0.4 dB of {e_thd:.2f}")
            check(abs(thdn - e_thdn) <= 0.4, f"      thdn within 0.4 dB of {e_thdn:.2f}")

    clean = [c for c in cases if not c[0].startswith("REVERSE")]
    for name, seg, freq, _ in clean:
        st = window_stats(seg, rate, freq)
        check(abs(st["fund"] - amp) <= 0.002, f"fund amplitude ~ {amp}: {name}")

    st = window_stats(cases[0][1], rate, 1000.0)
    check(st["thdn_db"] <= -120, "pure float32 tone: thdn at quantization floor (<= -120 dB)")
    st = window_stats(cases[3][1], rate, 1000.0)
    check(st["thdn_db"] <= -120, "DC offset excluded: thdn <= -120 dB")
    st = window_stats(cases[4][1], rate, 1000.0)
    check(st["thdn_db"] <= -110 and abs(st["freq_fit"] - 1000.4) < 0.01,
          "freq fit recovers 1000.4 Hz; ppm-level offset leaves no residual")
    st = window_stats(cases[5][1], rate, 1000.0)
    check(st["thdn_db"] > -10, "REVERSE control: byte-swapped tone fails the -80 dB criterion")
    check(st["ac1"] < st["ac1_theory"] - 0.05,
          "REVERSE control: ac1 far below its theoretical ceiling")
    st = window_stats(cases[1][1], rate, 1000.0)
    check(abs(st["ac1_theory"] - math.cos(two_pi * 1000.0 / rate)) < 1e-3,
          "ac1 ceiling for 1 kHz @ 48k is 0.99145 (not 0.999)")
    print("vaio_bridge_loopback_analyze self-test: " + ("PASS" if ok else "FAIL"))
    return 0 if ok else 1


def main():
    ap = argparse.ArgumentParser(description="VAIO bridge loopback raw analyzer")
    ap.add_argument("raw", nargs="?", help="float32 交错 raw 文件；与 --self-test 二选一")
    ap.add_argument("--rate", type=int, default=48000)
    ap.add_argument("--ch", type=int, default=2)
    ap.add_argument("--freq", type=float, default=1000.0)
    ap.add_argument("--windows", default="1-3,3-5")
    ap.add_argument("--buckets", type=int, default=0)
    ap.add_argument("--self-test", action="store_true",
                    help="不读文件，跑 THD+N/THD/ac1 口径自检")
    args = ap.parse_args()

    if args.self_test:
        return self_test()
    if not args.raw:
        ap.error("需要 raw 文件路径，或用 --self-test")

    data = open(args.raw, "rb").read()
    samples = struct.unpack("<%df" % (len(data) // 4), data)
    frames = len(samples) // args.ch
    print(f"frames={frames} dur={frames / args.rate:.2f}s ch={args.ch} rate={args.rate}")
    left = samples[0::args.ch]

    if args.buckets > 0:
        for s in range(min(args.buckets, int(frames / args.rate))):
            seg = left[s * args.rate:(s + 1) * args.rate]
            rms = math.sqrt(sum(x * x for x in seg) / len(seg))
            print(f"{s:4d}s rms={rms:.3f} {'#' * int(rms * 60)}")
        return

    for w in args.windows.split(","):
        t0, t1 = (float(v) for v in w.split("-"))
        seg = left[int(args.rate * t0):int(args.rate * t1)]
        if len(seg) < 5000:
            print(f"[{t0}-{t1}s] too short")
            continue
        st = window_stats(seg, args.rate, args.freq)
        print(
            f"[{t0}-{t1}s] peak={st['peak']:.3f} rms={st['rms']:.3f} "
            f"target@{args.freq:.0f}Hz={st['target']:.4f} "
            f"11k={st['h11k']:.4f} 19k={st['h19k']:.4f} "
            f"ac1={st['ac1']:.3f} (ceiling {st['ac1_theory']:.3f}) "
            f"maxstep={st['maxstep']:.3f}\n"
            f"           fund={st['fund']:.4f} fit={st['freq_fit']:.2f}Hz "
            f"thdn={_fmt_db(st['thdn_db'])} thd={_fmt_db(st['thd_db'])}"
        )


if __name__ == "__main__":
    sys.exit(main())
