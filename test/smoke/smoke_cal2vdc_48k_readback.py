# -*- coding: utf-8 -*-
"""smoke_cal2vdc_48k_readback.py — 校准换算器每个采样率各自拟合、逐段回读（TLS-149）。

背景：tools/themes/calibration/cal2vdc.py 此前只在 44.1k 拟合一次，把同一组
(gain, fc, q) 按各采样率数字化，48k 段从未对着 48k 的目标优化、也从未被
核对。2026-12-13 实测库内 8 条曲线：采样率本身带来的响应差 RMS
0.03～0.22 dB，3 条曲线在 48k 下相对 44.1k 明显退化。owner 裁定方案 B
（2026-12-13）：两段系数各自独立拟合。

判据：
  [C1] 换算器对每个采样率各拟合一次，逐段做序列化回读，并把偏差写进报告行
  [C2] 合成曲线：fit_peaks 每个采样率恰被调用一次且传入该采样率；两段系数
       分别等于各自那次拟合的参数在该采样率下的独立设计；报告行的 44.1k /
       48k 数据区 RMS 与独立重算一致
  [C3] 反向：48k 段写成 44.1k 那次拟合的参数 → 换算失败、不落盘
  [C4] 反向：缺 48k 段 → 换算失败（解析器先拦，到不了回读比对）
  [C5] 反向：去掉回读比对的变异副本对 [C3] 的场景不再报错（证明 [C3] 靠的就是这道比对）
  [C6] 库内报告带 48k 三列，值有限且非负；44.1k 拟合良好的曲线 48k 数据区
       RMS < 0.5 dB 且不超过 44.1k 的 1.5 倍 + 0.05 dB（共用拟合时期两条为
       3 倍、25 倍）；库内文件在位时两段节数相等、两段不同、极点在单位圆内
  [C7] 反向：变异副本只按 44.1k 拟合（传给 fit_peaks 的采样率写死）→ [C2]
       的「每个采样率各拟合一次」判据变红

[C2]–[C5]、[C7] 需要 numpy / scipy，缺失时自 SKIP；[C1] 与 [C6] 的报告部分
是纯源码 / 文件检查，库内 .vdc 不在 git 里，缺文件时该小项 SKIP。

用法：python test/smoke/smoke_cal2vdc_48k_readback.py（退出码 0 = 全绿）
"""
import csv
import importlib.util
import math
import os
import shutil
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TOOL_DIR = os.path.join(ROOT, "tools", "themes", "calibration")
LIB = os.path.join(ROOT, "assets", "ddc", "Microphone Calibration")
REPORT = os.path.join(LIB, "conversion_report.csv")
NEW_COLUMNS = ("rms_48k_db", "data_rms_48k_db", "data_max_48k_db")
DRIFT_GATE = "if not math.isfinite(drift) or drift > 0.01:"
FIT_CALL = "fit_peaks(grid_fs, target_fs, w_fs, fs, nsec, max_gain)"
BUILD_CALL = 'build_vdc_text({fs: fit[fs]["params"] for fs in TARGET_RATES})'

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""), flush=True)
    if not cond:
        FAIL.append(name)


def load_tool(name="cal2vdc_under_test", path=None):
    spec = importlib.util.spec_from_file_location(
        name, path or os.path.join(TOOL_DIR, "cal2vdc.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def source_checks():
    with open(os.path.join(TOOL_DIR, "cal2vdc.py"), "r", encoding="utf-8") as handle:
        src = handle.read()
    convert = src[src.index("def convert_one("):src.index("def inspect(")]
    check("[C1] 换算器对每个采样率各拟合一次、逐段序列化回读，并把偏差写进报告行",
          "TLS-149 方案 B" in src
          and "for fs in TARGET_RATES:" in convert
          and FIT_CALL in convert
          and BUILD_CALL in convert
          and "for fs in TARGET_RATES[1:]:" in convert
          and DRIFT_GATE in convert
          and "回读校验失败：SR_%d 段与该采样率拟合参数的最大偏差" in convert
          and "rate_deviation_stats(freqs, mags, fs, parsed[fs])" in convert
          and 'row["data_rms_%s_db" % tag]' in convert)


def independent_data_rms(freqs, mags, fs, sos):
    """不依赖换算器的响应计算：按 RBJ 二阶节定义在换算器同定义的网格上求
    数据区 RMS。网格定义照 build_target 的文档契约独立复刻。"""
    import numpy as np
    nyq = fs / 2.0
    f_lo = float(freqs.min())
    f_hi = float(min(freqs.max(), nyq * 0.98))
    grid = np.logspace(math.log10(max(f_lo * 0.5, 1.0)), math.log10(nyq), 240)
    target = np.interp(np.log10(grid), np.log10(freqs), mags)
    w = 2.0 * math.pi * grid / fs
    z1 = np.exp(-1j * w)
    z2 = z1 * z1
    resp = np.zeros_like(grid)
    for b0, b1, b2, a1, a2 in sos:
        h = (b0 + b1 * z1 + b2 * z2) / (1.0 + a1 * z1 + a2 * z2)
        resp += 20.0 * np.log10(np.abs(h) + 1e-30)
    data = (grid >= f_lo) & (grid <= f_hi)
    err = np.abs(resp - target)
    return float(np.sqrt(np.mean(err[data] ** 2))), float(np.max(err[data]))


def independent_peaking(fs, gain_db, fc, q):
    """RBJ peaking（Audio EQ Cookbook）的归一化系数 [b0,b1,b2,a1,a2]，独立于
    换算器实现。"""
    a = 10.0 ** (gain_db / 40.0)
    w0 = 2.0 * math.pi * fc / fs
    alpha = math.sin(w0) / (2.0 * q)
    cw = math.cos(w0)
    a0 = 1.0 + alpha / a
    return [(1.0 + alpha * a) / a0, -2.0 * cw / a0, (1.0 - alpha * a) / a0,
            -2.0 * cw / a0, (1.0 - alpha / a) / a0]


def within_48k_envelope(r44, r48):
    """方案 B 之后库内曲线应满足的关系：48k 数据区 RMS 与 44.1k 同一量级
    （各自拟合，没有谁天生更差）。共用拟合时期 ECM8000 D1303397118 是
    3.0 倍、GENERIC EXAMPLE 是 25 倍。"""
    return r48 < 0.5 and r48 <= 1.5 * r44 + 0.05


def write_curve(path):
    lines = []
    for i in range(60):
        f = 20.0 * (1000.0 ** (i / 59.0))          # 20 Hz .. 20 kHz
        m = 3.0 * math.sin(math.log(f / 20.0) * 1.7) + 1.5 * math.sin(math.log(f / 20.0) * 6.0)
        lines.append("%.3f %.4f" % (f, m))
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write("\n".join(lines) + "\n")


def run_convert(tool, src, outdir):
    rows = []
    return tool.convert_one(src, outdir, 8, "compensate", 24.0, 0.0, None, None,
                            0.0, 0.0, rows), rows


def behaviour_checks():
    try:
        import numpy as np
        import scipy  # noqa: F401
    except ImportError as exc:
        print("SKIP  [C2]-[C5]、[C7]：缺 numpy / scipy（%s）" % exc)
        return
    tool = load_tool()
    rates = tuple(tool.TARGET_RATES)
    fs44, fs48 = rates[0], rates[1]
    workdir = tempfile.mkdtemp(prefix="cal2vdc_perrate_")
    try:
        src = os.path.join(workdir, "curve.txt")
        write_curve(src)
        outdir = os.path.join(workdir, "out")
        captured = {"fs_calls": [], "fits": {}}
        real_fit = tool.fit_peaks

        def capturing_fit(grid, target, fit_w, fs, nsec, max_gain, seed=0):
            result = real_fit(grid, target, fit_w, fs, nsec, max_gain, seed)
            captured["fs_calls"].append(fs)
            captured["fits"][fs] = result
            return result

        tool.fit_peaks = capturing_fit
        row, _rows = run_convert(tool, src, outdir)
        tool.fit_peaks = real_fit
        vdc_path = os.path.join(outdir, *row["file"].split("/"))
        if not os.path.isfile(vdc_path):
            check("[C2] 换算产物存在", False, vdc_path)
            return
        with open(vdc_path, "r", encoding="utf-8") as handle:
            parsed = tool.parse_vdc_text(handle.read())
        freqs, mags, _meta = tool.read_curve(src)
        mags = -mags                                     # polarity=compensate

        # 每个采样率恰拟合一次，且传进去的就是该采样率。
        own_fit = captured["fs_calls"] == list(rates)
        # 两次拟合确实不同——相同的话下面「各段用自己的参数」无从分辨。
        differ = not np.array_equal(captured["fits"][fs44][0], captured["fits"][fs48][0])
        # 每段系数 = 该采样率那次拟合的参数在该采样率下的独立设计。
        design_gap = 0.0
        for fs in rates:
            want = np.array([independent_peaking(fs, g, fc, q)
                             for g, fc, q in captured["fits"][fs][0]])
            design_gap = max(design_gap, float(np.max(np.abs(want - parsed[fs]))))

        ok = own_fit and differ and design_gap < 1e-9 and all(col in row for col in NEW_COLUMNS)
        detail = "fs_calls=%s 两次拟合%s 各段对独立设计最大差 %.2e" % (
            captured["fs_calls"], "相同" if not differ else "不同", design_gap)
        for col, fs in (("data_rms_db", fs44), ("data_rms_48k_db", fs48)):
            want_rms, want_max = independent_data_rms(freqs, mags, fs, parsed[fs])
            got = row.get(col)
            ok = ok and got is not None and math.isfinite(float(got)) \
                and abs(float(got) - want_rms) < 0.005
            detail += " %s=%s 独立重算=%.4f" % (col, got, want_rms)
            if col == "data_rms_48k_db":
                ok = ok and abs(float(row["data_max_48k_db"]) - want_max) < 0.005
        check("[C2] 合成曲线：每个采样率各拟合一次，两段各用自己的参数，"
              "报告行的 44.1k / 48k 数据区 RMS 与独立重算一致", ok, detail)

        # 之后的场景不必再拟合：原样回放上面捕获的两次拟合结果（含真实
        # RMS——44.1k 的回读校验要拿它比对）。
        def replay_fit(grid, target, fit_w, fs, nsec, max_gain, seed=0):
            return captured["fits"][fs]

        tool.fit_peaks = replay_fit
        real_build = tool.build_vdc_text

        def reuse_44100_in_48k(p):
            return real_build({fs: p[fs44] for fs in p})

        def drop_48k(p):
            return real_build(p).partition(",SR_%d:" % fs48)[0]

        def expect_failure(label, patch, needle, tag):
            tool.build_vdc_text = patch
            out = os.path.join(workdir, "out_" + tag)
            message = ""
            try:
                run_convert(tool, src, out)
            except ValueError as exc:
                message = str(exc)
            finally:
                tool.build_vdc_text = real_build
            written = []
            for base, _dirs, names in os.walk(out):
                written += names
            check(label, needle in message and not written,
                  "message=%r written=%s" % (message, written))
            return message

        expect_failure("[C3] 反向：48k 段写成 44.1k 那次拟合的参数 → 换算失败、不落盘",
                       reuse_44100_in_48k, "SR_%d 段与该采样率拟合参数的最大偏差" % fs48,
                       "reuse44")
        # 缺段由 parse_vdc_text 先拦（它要求两段都在），到不了回读比对。
        expect_failure("[C4] 反向：缺 48k 段 → 换算失败（解析器先拦，不落盘）",
                       drop_48k, "VDC 缺 SR_%d/SR_%d 段" % (fs44, fs48), "drop48")
        tool.fit_peaks = real_fit

        with open(os.path.join(TOOL_DIR, "cal2vdc.py"), "r", encoding="utf-8") as handle:
            source = handle.read()
        if source.count(DRIFT_GATE) != 1 or source.count(FIT_CALL) != 1:
            check("[C5]/[C7] 反向：变异片段恰好各出现一次", False,
                  "回读比对 %d 次，拟合调用 %d 次" % (source.count(DRIFT_GATE), source.count(FIT_CALL)))
            return

        def mutated_copy(tag, old, new):
            path = os.path.join(workdir, "cal2vdc_%s.py" % tag)
            with open(path, "w", encoding="utf-8", newline="\n") as handle:
                handle.write(source.replace(old, new))
            return load_tool("cal2vdc_%s" % tag, path)

        # 变异副本一：去掉逐段序列化比对。此时 [C3] 的场景不再报错——证明
        # [C3] 靠的就是这道比对，而不是别的路径碰巧拦下。
        mutated = mutated_copy("nodrift", DRIFT_GATE, "if False:")
        mutated.fit_peaks = replay_fit
        mutated.build_vdc_text = reuse_44100_in_48k
        raised = ""
        try:
            run_convert(mutated, src, os.path.join(workdir, "out_nodrift"))
        except ValueError as exc:
            raised = str(exc)
        check("[C5] 反向：去掉回读比对的变异副本对「48k 段写成 44.1k 的参数」不再报错",
              raised == "", "变异副本仍报错：%r" % raised)

        # 变异副本二：退回共用拟合（传给 fit_peaks 的采样率写死成 44.1k）。
        # 回读比对拦不住它——两段对着同一份参数，自洽。只有 [C2] 的
        # 「每个采样率各拟合一次」能发现。
        mutated = mutated_copy("sharedfit", FIT_CALL,
                               "fit_peaks(grid_fs, target_fs, w_fs, TARGET_RATES[0], nsec, max_gain)")
        seen = []
        mutated.fit_peaks = lambda grid, target, fit_w, fs, nsec, max_gain, seed=0: (
            seen.append(fs) or captured["fits"][fs])
        try:
            run_convert(mutated, src, os.path.join(workdir, "out_sharedfit"))
            conversion = "成功"
        except ValueError as exc:
            conversion = "报错 %r" % exc
        check("[C7] 反向：只按 44.1k 拟合的变异副本转换照常成功，"
              "[C2] 的「每个采样率各拟合一次」判据对它变红",
              conversion == "成功" and seen == [fs44, fs44] and seen != list(rates),
              "转换%s fs 调用=%s" % (conversion, seen))
    finally:
        shutil.rmtree(workdir, ignore_errors=True)


def report_checks():
    if not os.path.isfile(REPORT):
        check("[C6] 库内换算报告存在", False, REPORT)
        return
    with open(REPORT, "r", encoding="utf-8-sig", newline="") as handle:
        rows = list(csv.DictReader(handle))
    ok = bool(rows) and all(col in rows[0] for col in NEW_COLUMNS)
    detail = ""
    for row in rows:
        for col in NEW_COLUMNS:
            value = float(row.get(col, "nan"))
            ok = ok and math.isfinite(value) and value >= 0.0
        r44, r48 = float(row["data_rms_db"]), float(row["data_rms_48k_db"])
        if r44 < 1.0:
            ok = ok and within_48k_envelope(r44, r48)
            detail += " %s %.3f/%.3f" % (row["model"][:18], r44, r48)
        print("      %-44s 44.1k 数据区 %-6s 48k 数据区 %-6s 最大 %s"
              % (row["source"][:44], row["data_rms_db"],
                 row.get("data_rms_48k_db"), row.get("data_max_48k_db")))
    check("[C6] 库内报告带 48k 三列，值有限且非负；44.1k 拟合良好的曲线 48k 数据区 "
          "RMS < 0.5 dB 且 ≤ 44.1k 的 1.5 倍 + 0.05 dB", ok, detail)
    # 反向自检：共用拟合时期的实测值不满足该关系（ECM8000 D1303397118
    # 44.1k 0.047 / 48k 0.143，GENERIC EXAMPLE 0.010 / 0.256）——判据对
    # 「退回共用拟合」是有牙的；方案 B 之后同一对值满足。
    check("[C6] 反向自检：共用拟合时期的实测值不满足该关系，方案 B 之后的满足",
          not within_48k_envelope(0.047, 0.143)
          and not within_48k_envelope(0.010, 0.256)
          and within_48k_envelope(0.047, 0.034))

    files = [row for row in rows if os.path.isfile(os.path.join(LIB, *row["file"].split("/")[1:]))]
    if not files:
        print("SKIP  [C6] 库内 .vdc 不在本机（不入 git），两段结构与稳定性未查")
        return
    try:
        import numpy  # noqa: F401  — 换算器模块本身依赖 numpy
    except ImportError as exc:
        print("SKIP  [C6] 库内 .vdc 的结构检查：缺 numpy（%s）" % exc)
        return
    parser = load_tool("cal2vdc_for_library").parse_vdc
    bad = []
    for row in files:
        path = os.path.join(LIB, *row["file"].split("/")[1:])
        try:
            parsed = parser(path)
        except (OSError, ValueError) as exc:
            bad.append("%s: %s" % (row["model"][:24], exc))
            continue
        shape_ok = all(parsed[fs].shape == (int(row["sections"]), 5) for fs in parsed) \
            and not (parsed[44100] == parsed[48000]).all()
        stable = True
        for sos in parsed.values():
            # 极点模：z^2 + a1 z + a2 = 0 的根都在单位圆内
            for _b0, _b1, _b2, a1, a2 in sos:
                disc = a1 * a1 - 4.0 * a2
                if disc >= 0.0:
                    radius = max(abs((-a1 + math.sqrt(disc)) / 2.0),
                                 abs((-a1 - math.sqrt(disc)) / 2.0))
                else:
                    radius = math.sqrt(a2)
                stable = stable and radius < 1.0
        if not (shape_ok and stable):
            bad.append("%s: 两段结构 %s 稳定 %s" % (row["model"][:24], shape_ok, stable))
    check("[C6] 库内 %d 个文件：两段节数相等且与报告一致、两段不同、极点在单位圆内"
          % len(files), not bad, "; ".join(bad))


def main():
    source_checks()
    report_checks()
    behaviour_checks()
    if FAIL:
        print("==== FAILED: %d 项失败" % len(FAIL))
        return 1
    print("ALL PASS：校准换算器每个采样率各自拟合、逐段回读（反向对照变红）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
