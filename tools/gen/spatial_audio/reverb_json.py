#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""reverb_json.py — 混响脉冲响应（IR）指标 JSON + EDC 曲线 SVG 生成器。

指标（Schroeder 反向积分，纯标准库估算）：
  EDT / T20 / T30：EDC 在 0..-10 / -5..-25 / -5..-35 dB 区间的线性斜率外推 ×60
  （能量不足或未低于阈值时该字段为 null，并写 reason）。
  noise_floor_db：末尾 10% 能量估计。
  dc_offset / peak / rms / duration_ms 等基础指标。

用法：
  python tools/run.py spatial-reverb-json <wav> [...] [--out out.json] [--svg-dir DIR]
说明：混响预设矩阵（19 预设 × 17 维）仍由已有 tools/gen/gen_reverb_presets.py 生成，
      本工具只面向混响脉冲响应 WAV 的测量与可视化。
"""
from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))
import audio_common as ac  # noqa: E402

DEFAULT_OUT = ROOT / "tools" / "data" / "spatial_audio" / "reverb_ir.json"
DEFAULT_SVG_DIR = ROOT / "tools" / "data" / "spatial_audio" / "reverb_svg"


def schroeder_edc(samples):
    """返回 EDC（dB，从 0 单调下降到负值）。"""
    total = sum(v * v for v in samples)
    if total <= 0:
        return [0.0] * len(samples)
    edc = [0.0] * len(samples)
    acc = 0.0
    for i in range(len(samples) - 1, -1, -1):
        acc += samples[i] * samples[i]
        edc[i] = 10.0 * math.log10(max(acc / total, 1e-12))
    return edc


def _fit_slope_db_per_s(edc, rate, hi_db, lo_db):
    """在 EDC ∈ [lo_db, hi_db] 内做最小二乘拟合，返回 (slope dB/s, n)。"""
    xs = []
    ys = []
    for i, v in enumerate(edc):
        if lo_db <= v <= hi_db:
            xs.append(i / rate)
            ys.append(v)
    if len(xs) < 8:
        return None, len(xs)
    n = len(xs)
    mx = sum(xs) / n
    my = sum(ys) / n
    den = sum((x - mx) ** 2 for x in xs)
    if den <= 0:
        return None, n
    num = sum((x - mx) * (y - my) for x, y in zip(xs, ys))
    slope = num / den
    return (slope if slope < 0 else None), n


def analyze_reverb_file(path):
    wav = ac.read_wav(path)
    rate = wav["sample_rate"]
    chans = wav["samples"]
    mono = [sum(ch[i] for ch in chans) / len(chans) for i in range(wav["frames"])]
    rec = {
        "path": Path(path).as_posix(),
        "channels": wav["channels"],
        "sample_rate": rate,
        "bits": wav["bits"],
        "format": wav["format"],
        "frames": wav["frames"],
        "duration_ms": round(wav["frames"] * 1000.0 / rate, 2),
        "peak": round(ac.peak(mono), 6),
        "rms": round(ac.rms(mono), 6),
        "dc": round(sum(mono) / max(1, len(mono)), 6),
    }
    edc = schroeder_edc(mono)
    tail_n = max(1, len(mono) // 10)
    tail_e = sum(v * v for v in mono[-tail_n:]) / tail_n
    rec["noise_floor_db"] = round(10.0 * math.log10(max(tail_e, 1e-18)), 2)
    for name, hi, lo in (("edt_s", 0.0, -10.0), ("t20_s", -5.0, -25.0), ("t30_s", -5.0, -35.0)):
        slope, n = _fit_slope_db_per_s(edc, rate, hi, lo)
        key = name.replace("_s", "_ms")
        if slope is None or slope >= 0:
            rec[name] = None
            rec[name + "_reason"] = f"EDC 在 [{lo}, {hi}] dB 区间样本不足（n={n}）"
        else:
            rec[name] = round(-60.0 / slope, 4)
            rec[key] = round(-60.0 / slope * 1000.0, 1)
    rec["edc_end_db"] = round(edc[-1], 2) if edc else 0.0
    return rec, edc


def render_edc_svg(rec, edc, out_path):
    W, H = 900, 360
    left, right, top, bottom = 60, 20, 30, 40
    w, h = W - left - right, H - top - bottom
    ymin, ymax = -70.0, 5.0
    n = len(edc)
    def sx(i): return left + i / max(1, n - 1) * w
    def sy(v): return top + (ymax - max(ymin, min(ymax, v))) / (ymax - ymin) * h
    body = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="Segoe UI, Arial, sans-serif">',
            f'<rect width="{W}" height="{H}" fill="#fff"/>']
    for db in (0, -10, -20, -30, -40, -50, -60, -70):
        body.append(f'<line x1="{left}" y1="{sy(db):.1f}" x2="{left + w}" y2="{sy(db):.1f}" stroke="#e5e5e5"/>')
        body.append(f'<text x="{left - 8}" y="{sy(db) + 3:.1f}" font-size="10" text-anchor="end" fill="#555">{db} dB</text>')
    pts = " ".join(f"{sx(i):.1f},{sy(v):.1f}" for i, v in enumerate(edc))
    body.append(f'<polyline points="{pts}" fill="none" stroke="#1f77b4" stroke-width="1.6"/>')
    title = Path(rec["path"]).name
    body.append(f'<text x="{left}" y="18" font-size="13" fill="#111">{ac.xml_escape(title)} — Schroeder EDC (T30={rec.get("t30_s")} s, EDT={rec.get("edt_s")} s)</text>')
    body.append(f'<text x="{left + w / 2}" y="{H - 10}" font-size="10" text-anchor="middle" fill="#555">time (0 .. {rec["duration_ms"]} ms)</text>')
    body.append("</svg>")
    Path(out_path).parent.mkdir(parents=True, exist_ok=True)
    Path(out_path).write_text("\n".join(body), encoding="utf-8")


def main(argv=None):
    ap = argparse.ArgumentParser(description="混响 IR 指标 JSON + EDC SVG 生成器")
    ap.add_argument("paths", nargs="+", help="混响 IR WAV 或目录")
    ap.add_argument("--out", default=str(DEFAULT_OUT))
    ap.add_argument("--svg-dir", default=str(DEFAULT_SVG_DIR), help="EDC SVG 输出目录；空字符串禁用")
    args = ap.parse_args(argv)
    files = []
    for raw in args.paths:
        p = Path(raw)
        targets = sorted(p.rglob("*.wav")) if p.is_dir() else [p]
        for f in targets:
            if f.name.startswith("._") or "__MACOSX" in f.parts:
                continue
            try:
                rec, edc = analyze_reverb_file(f)
            except Exception as exc:  # noqa: BLE001
                files.append({"path": f.as_posix(), "error": str(exc)})
                continue
            if args.svg_dir:
                svg = Path(args.svg_dir) / (f.stem + "_edc.svg")
                render_edc_svg(rec, edc, svg)
                rec["svg"] = svg.as_posix()
            files.append(rec)
    doc = {"schema": 1, "generator": "tools/gen/spatial_audio/reverb_json.py",
           "summary": {"count": len(files),
                       "errors": sum(1 for r in files if "error" in r)},
           "files": files}
    ac.write_json(args.out, doc)
    print(json.dumps({"out": str(args.out), "count": len(files)}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
