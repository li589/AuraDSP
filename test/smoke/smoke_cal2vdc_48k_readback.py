# -*- coding: utf-8 -*-
"""smoke_cal2vdc_48k_readback.py — 校准换算器对第二个采样率回读并登记偏差（TLS-149）。

背景：tools/themes/calibration/cal2vdc.py 此前只在 44.1k 拟合与回读校验。
VDC 里的 48k 段（同一组 (gain, fc, q) 在 48k 下重算的系数）从未被核对：
写错系数、把 44.1k 系数复用进 48k 段，都不会被发现；48k 响应对源曲线的
偏差也没有登记。2026-12-13 实测库内 8 条曲线（两采样率共同频段 ≤21.6 kHz）：
48k 数据区 RMS 0.06～0.38 dB，相对 44.1k 的额外偏差主要在 10 kHz 以上。

判据：
  [C1] 换算器对首采样率之外的每一段都做序列化回读，并把偏差写进报告行
  [C2] 合成曲线：报告行的 44.1k / 48k 数据区 RMS 与独立重算一致
  [C3] 反向：48k 段误用 44.1k 系数 → 换算失败、不落盘
  [C4] 反向：缺 48k 段 → 换算失败（解析器先拦，到不了回读比对）
  [C5] 反向：去掉回读比对的变异副本对 [C3] 的场景不再报错（证明 [C3] 靠的就是这道比对）
  [C6] 库内报告带 48k 三列，值有限且非负；44.1k 拟合良好的曲线 48k 数据区 RMS < 0.5 dB

[C2]–[C5] 需要 numpy / scipy，缺失时自 SKIP；[C1] 与 [C6] 是纯源码 / 文件检查。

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
REPORT = os.path.join(ROOT, "assets", "ddc", "Microphone Calibration",
                      "conversion_report.csv")
NEW_COLUMNS = ("rms_48k_db", "data_rms_48k_db", "data_max_48k_db")
DRIFT_GATE = "if not math.isfinite(drift) or drift > 0.01:"

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""), flush=True)
    if not cond:
        FAIL.append(name)


def load_tool(name="cal2vdc_under_test"):
    spec = importlib.util.spec_from_file_location(
        name, os.path.join(TOOL_DIR, "cal2vdc.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def source_checks():
    with open(os.path.join(TOOL_DIR, "cal2vdc.py"), "r", encoding="utf-8") as handle:
        src = handle.read()
    convert = src[src.index("def convert_one("):src.index("def inspect(")]
    check("[C1] 换算器对首采样率之外的每一段都做序列化回读，并把偏差写进报告行",
          "TLS-149（2026-12-13）" in src
          and "for fs in TARGET_RATES[1:]:" in convert
          and DRIFT_GATE in convert
          and "回读校验失败：缺 SR_%d 段" in convert
          and "回读校验失败：SR_%d 段与拟合参数的最大偏差" in convert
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
        import numpy  # noqa: F401
        import scipy  # noqa: F401
    except ImportError as exc:
        print("SKIP  [C2]-[C5]：缺 numpy / scipy（%s）" % exc)
        return
    tool = load_tool()
    fs44, fs48 = tool.TARGET_RATES[0], tool.TARGET_RATES[1]
    workdir = tempfile.mkdtemp(prefix="cal2vdc_48k_")
    try:
        src = os.path.join(workdir, "curve.txt")
        write_curve(src)
        outdir = os.path.join(workdir, "out")
        captured = {}
        real_fit = tool.fit_peaks

        def capturing_fit(*args, **kwargs):
            result = real_fit(*args, **kwargs)
            captured["fit"] = result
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
        ok = all(col in row for col in NEW_COLUMNS)
        detail = ""
        for col, fs in (("data_rms_db", fs44), ("data_rms_48k_db", fs48)):
            want_rms, want_max = independent_data_rms(freqs, mags, fs, parsed[fs])
            got = row.get(col)
            ok = ok and got is not None and math.isfinite(float(got)) \
                and abs(float(got) - want_rms) < 0.005
            detail += " %s=%s 独立重算=%.4f" % (col, got, want_rms)
            if col == "data_rms_48k_db":
                ok = ok and abs(float(row["data_max_48k_db"]) - want_max) < 0.005
        check("[C2] 合成曲线：报告行的 44.1k / 48k 数据区 RMS 与独立重算一致", ok, detail)

        # 之后的反向场景不必再拟合：原样回放上面捕获的拟合结果（含真实 RMS——
        # 44.1k 的回读校验要拿它比对，桩一个假 RMS 会让旧检查抢在新检查前触发）。
        tool.fit_peaks = lambda *args, **kwargs: captured["fit"]
        real_build = tool.build_vdc_text
        stem = "reuse44"

        def reuse_44100_in_48k(p):
            text = real_build(p)
            head, sep, tail = text.partition(",SR_%d:" % fs48)
            return head + sep + head.split("SR_%d:" % fs44, 1)[1]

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

        expect_failure("[C3] 反向：48k 段误用 44.1k 系数 → 换算失败、不落盘",
                       reuse_44100_in_48k, "SR_%d 段与拟合参数的最大偏差" % fs48,
                       stem)
        # 缺段由 parse_vdc_text 先拦（它要求两段都在），到不了回读比对。
        expect_failure("[C4] 反向：缺 48k 段 → 换算失败（解析器先拦，不落盘）",
                       drop_48k, "VDC 缺 SR_%d/SR_%d 段" % (fs44, fs48), "drop48")
        tool.fit_peaks = real_fit

        # 变异副本：去掉序列化比对。此时 [C3] 的场景不再报错——证明 [C3]
        # 靠的就是这道比对，而不是别的路径碰巧拦下。
        with open(os.path.join(TOOL_DIR, "cal2vdc.py"), "r", encoding="utf-8") as handle:
            source = handle.read()
        if source.count(DRIFT_GATE) != 1:
            check("[C5] 反向：变异片段恰好出现一次", False,
                  "出现 %d 次" % source.count(DRIFT_GATE))
            return
        mut_path = os.path.join(workdir, "cal2vdc_mutated.py")
        with open(mut_path, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(source.replace(DRIFT_GATE, "if False:"))
        spec = importlib.util.spec_from_file_location("cal2vdc_mutated", mut_path)
        mutated = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mutated)
        mutated.fit_peaks = lambda *args, **kwargs: captured["fit"]
        mutated.build_vdc_text = reuse_44100_in_48k
        raised = ""
        try:
            run_convert(mutated, src, os.path.join(workdir, "out_mutated"))
        except ValueError as exc:
            raised = str(exc)
        check("[C5] 反向：去掉回读比对的变异副本对「48k 段误用 44.1k 系数」不再报错",
              raised == "", "变异副本仍报错：%r" % raised)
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
    printed = False
    for row in rows:
        for col in NEW_COLUMNS:
            value = float(row.get(col, "nan"))
            ok = ok and math.isfinite(value) and value >= 0.0
        if float(row["data_rms_db"]) < 1.0:
            ok = ok and float(row["data_rms_48k_db"]) < 0.5
        if not printed:
            detail = "首行 %s" % {col: row.get(col) for col in NEW_COLUMNS}
            printed = True
        print("      %-44s 44.1k 数据区 %-6s 48k 数据区 %-6s 最大 %s"
              % (row["source"][:44], row["data_rms_db"],
                 row.get("data_rms_48k_db"), row.get("data_max_48k_db")))
    check("[C6] 库内报告带 48k 三列，值有限且非负；44.1k 拟合良好的曲线 48k 数据区 RMS < 0.5 dB",
          ok, detail)


def main():
    source_checks()
    report_checks()
    behaviour_checks()
    if FAIL:
        print("==== FAILED: %d 项失败" % len(FAIL))
        return 1
    print("ALL PASS：校准换算器对第二个采样率回读并登记偏差（反向对照变红）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
