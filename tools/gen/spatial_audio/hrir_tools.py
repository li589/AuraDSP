#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""hrir_tools.py — HRIR/BRIR 数据集 → AuraDSP 导入 profile、AHR1 与可视化报告。

子命令：
  build    从公开数据集按 32 方向规则构建 manifest.json + WAV profile
  ahr1     profile 目录 → AHR1 二进制（App 持久化格式）
  analyze  测量 ITD/ILD/起始延迟，产出 JSON + SVG 报告

方位约定（重要）：
  AuraDSP 引擎（dsp_spatial.cpp kSpatDeg=-30/0/+30）：az<0 = 左侧、az>0 = 右侧。
  MIT KEMAR 命名 az 0..180 且 az=90 实测右耳领先 → 正方向即右侧，可直接映射；
  左半区用镜像（左右耳 IR 互换）补齐。
  SADIE II 命名 az 0..360 且 az=90 实测左耳领先 → 需取负映射到 AuraDSP。

用法：
  python tools/run.py spatial-hrir build --dataset mit-kemar
  python tools/run.py spatial-hrir analyze --out-svg tools/data/spatial_audio/hrir_report.svg
"""
from __future__ import annotations

import argparse
import json
import math
import re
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

DEFAULT_SOURCE = ROOT / "test" / "data" / "Spatial Sound Test Audio"
DEFAULT_PROFILE = ROOT / "test" / "data" / "my_hrir_profile"
DEFAULT_DATA_DIR = ROOT / "tools" / "data" / "spatial_audio"

# 32 方向设计：el=0/±30 各 8 方位，el=+60/-40 各 4 方位（KEMAR 仰角实测范围 -40..+90）
MIT_KEMAR_PLAN = [
    (0, [-135, -90, -45, 0, 45, 90, 135, 180]),
    (30, [-132, -90, -48, 0, 48, 90, 132, 180]),
    (-30, [-132, -90, -48, 0, 48, 90, 132, 180]),
    (60, [-90, 0, 90, 180]),
    (-40, [-90, 0, 90, 180]),
]
# SADIE 网格更密：仰角取 ±30/±60，方位统一 45° 步进（实际值由吸附决定）
SADIE_PLAN = [
    (0, [-135, -90, -45, 0, 45, 90, 135, 180]),
    (30, [-135, -90, -45, 0, 45, 90, 135, 180]),
    (-30, [-135, -90, -45, 0, 45, 90, 135, 180]),
    (60, [-90, 0, 90, 180]),
    (-60, [-90, 0, 90, 180]),
]


def _wrap_az(az):
    """归一化到 (-180, 180]。"""
    a = (az + 180.0) % 360.0 - 180.0
    return 180.0 if a == -180.0 else a


def _fmt_angle(v):
    s = f"{v:g}"
    return s


def _profile_filename(az, el):
    return f"az{_fmt_angle(az)}_el{_fmt_angle(el)}.wav".replace("+-", "-")


# --------------------------------------------------------------------------
# 球面几何 / 最远点采样 / 覆盖误差
# --------------------------------------------------------------------------
def _unit_vec(az, el):
    a = math.radians(az)
    e = math.radians(el)
    return (math.cos(e) * math.cos(a), math.cos(e) * math.sin(a), math.sin(e))


def _ang_deg(v1, v2):
    dot = max(-1.0, min(1.0, v1[0] * v2[0] + v1[1] * v2[1] + v1[2] * v2[2]))
    return math.degrees(math.acos(dot))


def select_farthest_dirs(candidates, k=32, seed_az=0.0, seed_el=0.0):
    """球面最远点采样：先取最接近种子方向（默认正前方）的点，随后每步取
    距已选集合最近邻角最大的候选。候选元素为 (az, el, payload...)，返回同构列表
    （按 (el, az) 排序，去重同向量点如极点多个方位）。"""
    uniq = []
    seen = {}
    for c in candidates:
        v = _unit_vec(c[0], c[1])
        key = (round(v[0], 4), round(v[1], 4), round(v[2], 4))
        if key in seen:
            continue
        seen[key] = len(uniq)
        uniq.append((c, v))
    if len(uniq) <= k:
        return [c for c, _ in uniq]
    vecs = [v for _, v in uniq]
    seed = _unit_vec(seed_az, seed_el)
    start = min(range(len(uniq)), key=lambda i: _ang_deg(vecs[i], seed))
    chosen = [start]
    chosen_set = {start}
    mind = [_ang_deg(vecs[start], v) for v in vecs]
    while len(chosen) < k:
        best = -1
        best_d = -1.0
        for i in range(len(uniq)):
            if i in chosen_set:
                continue
            if mind[i] > best_d:
                best_d = mind[i]
                best = i
        if best < 0:
            break
        chosen.append(best)
        chosen_set.add(best)
        cv = vecs[best]
        for i, v in enumerate(vecs):
            if i in chosen_set:
                continue
            d = _ang_deg(cv, v)
            if d < mind[i]:
                mind[i] = d
    picked = [uniq[i][0] for i in chosen]
    picked.sort(key=lambda c: (c[1], c[0]))
    return picked


def coverage_stats(az_el_pairs, step=5.0, el_min=-90.0, el_max=90.0):
    """在给定仰角带的规则经纬网上计算到最近方向的角度距离统计（度）。"""
    vecs = [_unit_vec(az, el) for az, el in az_el_pairs]
    if not vecs:
        raise ValueError("方向集合为空")
    step = float(step)
    el_vals = []
    e = el_min
    while e <= el_max + 1e-9:
        el_vals.append(e)
        e += step
    ds = []
    worst = None
    for el in el_vals:
        # 极点处仅取一个方位，避免重复计权
        if abs(abs(el) - 90.0) < 1e-9:
            azs = [0.0]
        else:
            azs = []
            a = -180.0
            while a < 180.0 - 1e-9:
                azs.append(a)
                a += step
        for az in azs:
            p = _unit_vec(az, el)
            d = min(_ang_deg(p, v) for v in vecs)
            ds.append(d)
            if worst is None or d > worst[0]:
                worst = (d, az, el)
    ds.sort()
    n = len(ds)
    return {
        "grid_step_deg": step,
        "el_min": el_min,
        "el_max": el_max,
        "samples": n,
        "mean_deg": round(sum(ds) / n, 2),
        "median_deg": round(ds[n // 2], 2),
        "p95_deg": round(ds[min(n - 1, int(0.95 * n))], 2),
        "max_deg": round(ds[-1], 2),
        "worst_at": {"az": worst[1], "el": worst[2]},
    }


# --------------------------------------------------------------------------
# MIT KEMAR 构建
# --------------------------------------------------------------------------
_MIT_RE = re.compile(r"^H(-?\d+)e(\d{3})a?\.wav$")


def _index_kemar(compact_dir):
    index = {}
    for p in sorted(Path(compact_dir).rglob("*.wav")):
        m = _MIT_RE.match(p.name)
        if not m:
            continue
        el = int(m.group(1))
        az = int(m.group(2))
        index[(el, az)] = p
    if not index:
        raise SystemExit(f"未在 {compact_dir} 找到 MIT KEMAR compact WAV")
    return index


def _mit_kemar_classic_candidates():
    return [(az, el) for el, az_list in MIT_KEMAR_PLAN for az in az_list]


def _mit_kemar_all_candidates(index):
    cands = []
    for (el, az_abs) in sorted(index.keys()):
        cands.append((az_abs, el))
        if 0 < az_abs < 180:
            cands.append((-az_abs, el))
    return cands


def build_mit_kemar(source_root, out_dir, name="MIT KEMAR compact (32 dir)",
                    _plan=None, layout="farthest"):
    compact_dir = Path(source_root) / "02_MIT_KEMAR_Permissive" / "WAV" / "compact"
    index = _index_kemar(compact_dir)
    if _plan is not None:
        plan = _plan
    elif layout == "classic":
        plan = MIT_KEMAR_PLAN
    else:
        picked = select_farthest_dirs(_mit_kemar_all_candidates(index), 32)
        plan = []
        for az, el in picked:
            for e, lst in plan:
                if abs(e - el) < 1e-9:
                    lst.append(az)
                    break
            else:
                plan.append((el, [az]))
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    directions = []
    missing = []
    for el, az_list in plan:
        for az in az_list:
            az_abs = abs(az)
            src = index.get((el, az_abs))
            if src is None:
                missing.append((el, az))
                continue
            wav = ac.read_wav(src)
            if wav["channels"] != 2:
                raise SystemExit(f"源文件不是双声道: {src}")
            left, right = wav["samples"][0], wav["samples"][1]
            if az < 0:
                left, right = right, left  # 半空间镜像：左右耳互换
            fname = _profile_filename(az, el)
            ac.write_wav(out_dir / fname, [left, right], wav["sample_rate"],
                         bits=wav["bits"], fmt=wav["format"])
            directions.append({"az": az, "el": el, "file": fname})
    if missing:
        raise SystemExit(f"MIT KEMAR 缺少方向: {missing}")
    manifest = {"version": 1, "name": name, "taps": 128, "directions": directions}
    ac.write_json(out_dir / "manifest.json", manifest)
    (out_dir / "README.txt").write_text(
        "MIT KEMAR Compact HRIR profile for AuraDSP\n"
        "Source: MIT Media Lab KEMAR HRTF dataset (permissive / MIT-style license).\n"
        f"Generated by tools/gen/spatial_audio/hrir_tools.py (build --dataset mit-kemar, layout={layout}).\n"
        "Left-side directions are mirrored from the right half by swapping L/R.\n"
        "Attribution: MIT Media Lab, KEMAR HRTF measurements (Bill Gardner / Keith Martin).\n",
        encoding="utf-8")
    prof = ac.load_profile_dir(out_dir)
    cov = coverage_stats([(d["az"], d["el"]) for d in prof["directions"]],
                         step=5.0, el_min=-40.0, el_max=90.0)
    cov_full = coverage_stats([(d["az"], d["el"]) for d in prof["directions"]], step=5.0)
    return {"dataset": "mit-kemar", "layout": layout, "profile_dir": str(out_dir),
            "name": prof["name"], "count": prof["count"], "taps": prof["taps"],
            "sample_rate": prof["sample_rate"],
            "coverage_in_dataset_band": cov, "coverage_full_sphere": cov_full}


# --------------------------------------------------------------------------
# SADIE II H3 构建（256 tap 源 → 常量裁剪到 128 tap，保留相对 ITD）
# --------------------------------------------------------------------------
_SADIE_RE = re.compile(r"^azi_(\d+(?:,\d+)?)_ele_(-?\d+(?:,\d+)?)\.wav$")


def _index_sadie(wav_dir):
    pts = []
    for p in sorted(Path(wav_dir).glob("*.wav")):
        m = _SADIE_RE.match(p.name)
        if not m:
            continue
        az = float(m.group(1).replace(",", "."))
        el = float(m.group(2).replace(",", "."))
        pts.append((az, el, p))
    if not pts:
        raise SystemExit(f"未在 {wav_dir} 找到 SADIE WAV")
    return pts


def _snap_sadie(pts, desired_az, desired_el, max_delta=4.0):
    best = None
    for az, el, p in pts:
        if abs(el - desired_el) > 0.01:
            continue
        d = abs(((az - desired_az + 180.0) % 360.0) - 180.0)
        if d <= max_delta and (best is None or d < best[0]):
            best = (d, az, el, p)
    if best is None:
        raise SystemExit(f"SADIE 缺少接近 az={desired_az} el={desired_el} 的方向")
    return best[1], best[2], best[3]


def build_sadie_h3(source_root, out_dir, name="SADIE II H3 HRIR (32 dir)",
                   _plan=None, layout="farthest"):
    wav_dir = (Path(source_root) / "01_SADIE_II_Apache-2.0" / "WAV_Sample_Subject_H3"
               / "H3" / "H3_HRIR_WAV" / "48K_24bit")
    pts = _index_sadie(wav_dir)
    chosen = []  # (az_aura, el, path)
    if _plan is not None or layout == "classic":
        plan = _plan or SADIE_PLAN
        used = set()
        for el, az_list in plan:
            for az_aura in az_list:
                az_sadie = (-az_aura) % 360.0  # AuraDSP az → SADIE az（取负/环绕）
                az_s, el_s, path = _snap_sadie(pts, az_sadie, el)
                key = (round(az_s, 2), round(el_s, 2))
                if key in used:
                    raise SystemExit(f"SADIE 方向吸附重复: {key}")
                used.add(key)
                chosen.append((_wrap_az(-az_s), el_s, path))
    else:
        cands = [(_wrap_az(-az_s), el, path) for az_s, el, path in pts]
        chosen = select_farthest_dirs(cands, 32)
    # 读入全部源，求公共裁剪偏移（保留方向间相对 ITD）
    loaded = []
    min_onset = None
    for az, el, path in chosen:
        wav = ac.read_wav(path)
        left, right = wav["samples"][0], wav["samples"][1]
        for ch in (left, right):
            o = ac.first_onset(ch)
            if o >= 0 and (min_onset is None or o < min_onset):
                min_onset = o
        loaded.append((az, el, wav["sample_rate"], left, right))
    offset = max(0, (min_onset or 0) - 8)
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    directions = []
    for az, el, rate, left, right in loaded:
        n = 128
        trimmed = [
            (left[offset:offset + n] + [0.0] * max(0, n - len(left[offset:offset + n])))[:n],
            (right[offset:offset + n] + [0.0] * max(0, n - len(right[offset:offset + n])))[:n],
        ]
        fname = _profile_filename(az, el)
        ac.write_wav(out_dir / fname, trimmed, rate, bits=24, fmt="pcm")
        directions.append({"az": az, "el": el, "file": fname})
    manifest = {"version": 1, "name": name, "taps": 128, "directions": directions}
    ac.write_json(out_dir / "manifest.json", manifest)
    (out_dir / "README.txt").write_text(
        "SADIE II H3 HRIR profile for AuraDSP\n"
        "Source: University of York SADIE II dataset (Apache-2.0; retain attribution/notice).\n"
        "Generated by tools/gen/spatial_audio/hrir_tools.py (build --dataset sadie-h3).\n"
        f"Trimmed {offset} leading samples with a CONSTANT offset across directions, 128 taps.\n",
        encoding="utf-8")
    prof = ac.load_profile_dir(out_dir)
    cov = coverage_stats([(d["az"], d["el"]) for d in prof["directions"]], step=5.0)
    return {"dataset": "sadie-h3", "layout": layout, "profile_dir": str(out_dir),
            "name": prof["name"], "count": prof["count"], "taps": prof["taps"],
            "sample_rate": prof["sample_rate"], "trim_offset": offset,
            "coverage_full_sphere": cov}


# --------------------------------------------------------------------------
# 分析 + SVG
# --------------------------------------------------------------------------
def analyze_profile(profile):
    rate = profile["sample_rate"]
    rows = []
    for d in profile["directions"]:
        left, right = d["left"], d["right"]
        m = ac.estimate_itd_ild(left, right, rate)
        rows.append({
            "az": d["az"], "el": d["el"],
            "left_onset": m["left_onset"], "right_onset": m["right_onset"],
            "left_peak": round(ac.peak(left), 5), "right_peak": round(ac.peak(right), 5),
            "left_rms_db": round(ac.db_amp(ac.rms(left)), 3),
            "right_rms_db": round(ac.db_amp(ac.rms(right)), 3),
            "itd_samples": m["itd_samples"], "itd_ms": m["itd_ms"],
            "onset_itd_samples": m["onset_itd_samples"],
            "onset_itd_ms": m["onset_itd_ms"],
            "ild_db": m["ild_db"],
            "left_lead": m["itd_samples"] > 0 or (m["itd_samples"] == 0 and m["onset_itd_samples"] > 0),
            "right_lead": m["itd_samples"] < 0 or (m["itd_samples"] == 0 and m["onset_itd_samples"] < 0),
        })
    # 符号自检：侧向（45°≤|az|≤150°、|el|≤20°）左方应左耳领先、右方应右耳领先
    # （排除 ±180° 附近左右耳线索对称/微弱的模糊区，也覆盖不到 el=0 的稀疏采样）
    checks = []
    consistent = 0
    for r in rows:
        if abs(r["el"]) <= 20 and 45 <= abs(r["az"]) <= 150:
            expect_left = r["az"] < 0
            ok = bool(r["left_lead"] if expect_left else r["right_lead"])
            if ok:
                consistent += 1
            checks.append({"az": r["az"], "el": r["el"],
                           "expect": "left_lead" if expect_left else "right_lead",
                           "itd_ms": r["itd_ms"], "ild_db": r["ild_db"], "ok": ok})
    side_rows = [r for r in rows if r["az"] < -20]
    summary = {
        "name": profile["name"],
        "directions": profile["count"],
        "taps": profile["taps"],
        "sample_rate": profile["sample_rate"],
        "azimuth_convention": "AuraDSP: az<0=left, az>0=right; ITD>0/ILD>0 = left ear leads/louder",
        "side_check": checks,
        "side_check_counts": {"checked": len(checks), "consistent": consistent},
        "side_check_all_ok": (consistent == len(checks)) if checks else None,
        "left_side_mean_itd_ms": round(sum(r["itd_ms"] for r in side_rows) / len(side_rows), 4) if side_rows else None,
        "max_abs_itd_ms": max((abs(r["itd_ms"]) for r in rows), default=0),
        "max_abs_ild_db": max((abs(r["ild_db"]) for r in rows), default=0),
        "coverage_deg": coverage_stats([(d["az"], d["el"]) for d in profile["directions"]],
                                       step=5.0),
    }
    return {"summary": summary, "directions": rows}


def _svg_panel_map(rows, cx, cy, r):
    """俯视图：ITD 着色（蓝=左耳领先/声源偏左，红=右耳领先），半径按仰角。"""
    parts = []
    parts.append(f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="#fafafa" stroke="#333" stroke-width="1"/>')
    for frac in (0.5, 1.0):
        parts.append(f'<circle cx="{cx}" cy="{cy}" r="{r * frac}" fill="none" stroke="#ddd" stroke-width="1"/>')
    parts.append(f'<line x1="{cx - r}" y1="{cy}" x2="{cx + r}" y2="{cy}" stroke="#ddd"/>')
    parts.append(f'<line x1="{cx}" y1="{cy - r}" x2="{cx}" y2="{cy + r}" stroke="#ddd"/>')
    max_itd = max((abs(x["itd_ms"]) for x in rows), default=1.0) or 1.0
    # 俯视投影：AuraDSP az<0 左 → 屏幕左侧；前(0°)朝上
    for d in rows:
        az = math.radians(d["az"])
        el = math.radians(d["el"])
        # 水平半径按 cos(el) 收缩，仰角越高越靠中心
        rho = r * 0.92 * max(0.15, math.cos(el))
        x = cx + rho * math.sin(az)  # AuraDSP az<0 = 左 → 屏幕左侧
        y = cy - rho * math.cos(az)
        t = max(-1.0, min(1.0, d["itd_ms"] / max_itd))
        if t >= 0:  # 左耳领先 → 蓝
            col = f"rgb({int(255 - 160 * t)},{int(255 - 110 * t)},{255})"
        else:
            col = f"rgb(255,{int(255 - 130 * (-t))},{int(255 - 170 * (-t))})"
        parts.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="5" fill="{col}" stroke="#333" stroke-width="0.6"/>')
        if abs(d["el"]) < 1:
            parts.append(f'<text x="{x:.1f}" y="{y - 8:.1f}" font-size="9" text-anchor="middle" fill="#333">{_fmt_angle(d["az"])}</text>')
    parts.append(f'<text x="{cx}" y="{cy - r - 10}" font-size="12" text-anchor="middle" fill="#111">Top view (dot color = ITD: blue left lead, red right lead)</text>')
    return "\n".join(parts)


def _svg_panel_ild(rows, x0, y0, w, h):
    parts = [f'<rect x="{x0}" y="{y0}" width="{w}" height="{h}" fill="#fafafa" stroke="#333"/>']
    el0 = [d for d in rows if abs(d["el"]) <= 1]
    el0.sort(key=lambda d: d["az"])
    if not el0:
        return "\n".join(parts)
    max_ild = max(3.0, max(abs(d["ild_db"]) for d in el0))
    def sx(az): return x0 + (az + 180.0) / 360.0 * w
    def sy(v): return y0 + h / 2.0 - (v / max_ild) * (h / 2.0 - 12)
    parts.append(f'<line x1="{x0}" y1="{sy(0):.1f}" x2="{x0 + w}" y2="{sy(0):.1f}" stroke="#999" stroke-dasharray="3,3"/>')
    pts = " ".join(f"{sx(d['az']):.1f},{sy(d['ild_db']):.1f}" for d in el0)
    parts.append(f'<polyline points="{pts}" fill="none" stroke="#1f77b4" stroke-width="1.4"/>')
    for d in el0:
        parts.append(f'<circle cx="{sx(d["az"]):.1f}" cy="{sy(d["ild_db"]):.1f}" r="2.4" fill="#1f77b4"/>')
    parts.append(f'<text x="{x0 + w / 2}" y="{y0 - 6}" font-size="12" text-anchor="middle" fill="#111">ILD (dB, + = left louder) vs azimuth (el=0)</text>')
    parts.append(f'<text x="{x0}" y="{y0 + h + 14}" font-size="9" fill="#333">-180</text>')
    parts.append(f'<text x="{x0 + w - 24}" y="{y0 + h + 14}" font-size="9" fill="#333">+180</text>')
    return "\n".join(parts)


def _svg_panel_ir(profile, x0, y0, w, h, pick=((0, 0), (-90, 0), (90, 0))):
    parts = [f'<rect x="{x0}" y="{y0}" width="{w}" height="{h}" fill="#fafafa" stroke="#333"/>']
    rows = profile["directions"]
    taps = profile["taps"]
    by = {}
    for d in rows:
        by[(round(d["az"]), round(d["el"]))] = d
    sel = [by[k] for k in pick if k in by][:3]
    if not sel:
        return "\n".join(parts)
    half = h / len(sel)
    for si, d in enumerate(sel):
        base = y0 + si * half + half * 0.5
        amp = half * 0.42 / max(ac.peak(d["left"] + d["right"]), 1e-9)
        for ear, color in (("left", "#1f77b4"), ("right", "#d62728")):
            pts = []
            for i, v in enumerate(d[ear]):
                x = x0 + 4 + i / max(1, taps - 1) * (w - 8)
                y = base - v * amp
                pts.append(f"{x:.1f},{y:.1f}")
            parts.append(f'<polyline points="{" ".join(pts)}" fill="none" stroke="{color}" stroke-width="1" opacity="0.85"/>')
        parts.append(f'<text x="{x0 + 4}" y="{base - half * 0.36:.1f}" font-size="9" fill="#333">az={_fmt_angle(d["az"])} el={_fmt_angle(d["el"])} (blue L / red R)</text>')
    parts.append(f'<text x="{x0 + w / 2}" y="{y0 - 6}" font-size="12" text-anchor="middle" fill="#111">Impulse responses (taps={taps})</text>')
    return "\n".join(parts)


def _svg_panel_mag(profile, x0, y0, w, h):
    parts = [f'<rect x="{x0}" y="{y0}" width="{w}" height="{h}" fill="#fafafa" stroke="#333"/>']
    by = {(round(d["az"]), round(d["el"])): d for d in profile["directions"]}
    d = by.get((0, 0))
    if d is None:
        return "\n".join(parts)
    rate = profile["sample_rate"]
    nfft = 512
    mags = []
    for ear, color in (("left", "#1f77b4"), ("right", "#d62728")):
        m = ac.magnitude_response_db(d[ear], nfft=nfft)
        mags.append((ear, color, m))
    ymin, ymax = -60.0, 12.0
    def sx(i, n): return x0 + i / (n - 1) * w
    def sy(v): return y0 + h - (max(ymin, min(ymax, v)) - ymin) / (ymax - ymin) * h
    for db_tick in (0, -20, -40, -60):
        parts.append(f'<line x1="{x0}" y1="{sy(db_tick):.1f}" x2="{x0 + w}" y2="{sy(db_tick):.1f}" stroke="#ddd"/>')
        parts.append(f'<text x="{x0 + 2}" y="{sy(db_tick) - 2:.1f}" font-size="8" fill="#666">{db_tick}dB</text>')
    n = len(mags[0][2])
    for ear, color, m in mags:
        pts = " ".join(f"{sx(i, n):.1f},{sy(v):.1f}" for i, v in enumerate(m))
        parts.append(f'<polyline points="{pts}" fill="none" stroke="{color}" stroke-width="1.3"/>')
    parts.append(f'<text x="{x0 + w / 2}" y="{y0 - 6}" font-size="12" text-anchor="middle" fill="#111">Magnitude response az=0 el=0 (0..{rate // 2 // 1000}kHz, blue L / red R)</text>')
    return "\n".join(parts)


def render_report_svg(profile, analysis):
    W, H = 1200, 860
    body = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="Segoe UI, Arial, sans-serif">',
            f'<rect width="{W}" height="{H}" fill="#ffffff"/>',
            f'<text x="20" y="28" font-size="18" font-weight="bold" fill="#111">{ac.xml_escape(profile["name"])} — {analysis["summary"]["directions"]} dirs · {analysis["summary"]["taps"]} taps · {analysis["summary"]["sample_rate"]} Hz</text>']
    body.append(_svg_panel_map(analysis["directions"], 250, 260, 190))
    body.append(_svg_panel_ild(analysis["directions"], 500, 90, 640, 300))
    body.append(_svg_panel_ir(profile, 60, 530, 520, 280))
    body.append(_svg_panel_mag(profile, 640, 530, 500, 280))
    sc = analysis["summary"].get("side_check_all_ok")
    body.append(f'<text x="20" y="{H - 12}" font-size="11" fill="{"#0a7a2f" if sc else "#b00020"}">side-check (el=0, |az|=90..135 expectation): {sc}</text>')
    body.append("</svg>")
    return "\n".join(body)


# --------------------------------------------------------------------------
# CLI
# --------------------------------------------------------------------------
def main(argv=None):
    ap = argparse.ArgumentParser(description="AuraDSP HRIR 工具：构建 profile / AHR1 / 分析可视化")
    sub = ap.add_subparsers(dest="cmd", required=True)

    b = sub.add_parser("build", help="从数据集构建导入 profile")
    b.add_argument("--dataset", choices=["mit-kemar", "sadie-h3"], default="mit-kemar")
    b.add_argument("--source", default=str(DEFAULT_SOURCE), help="Spatial Sound Test Audio 根目录")
    b.add_argument("--out", default=str(DEFAULT_PROFILE), help="输出 profile 目录")
    b.add_argument("--name", default=None)
    b.add_argument("--layout", choices=["farthest", "classic"], default="farthest",
                   help="farthest=球面最远点均匀覆盖（默认）；classic=原手工环带布局")

    a = sub.add_parser("ahr1", help="profile → AHR1 二进制")
    a.add_argument("--profile", default=str(DEFAULT_PROFILE))
    a.add_argument("--out", default=str(DEFAULT_DATA_DIR / "my_hrir_profile.ahr1"))

    z = sub.add_parser("analyze", help="ITD/ILD/起始延迟分析 + SVG 报告")
    z.add_argument("--profile", default=str(DEFAULT_PROFILE))
    z.add_argument("--out-json", default=str(DEFAULT_DATA_DIR / "hrir_analysis.json"))
    z.add_argument("--out-svg", default=str(DEFAULT_DATA_DIR / "hrir_report.svg"))

    c = sub.add_parser("coverage", help="32 方向最近邻覆盖角误差统计（无需 h5py）")
    c.add_argument("--profile", default=str(DEFAULT_PROFILE))
    c.add_argument("--step", type=float, default=5.0, help="经纬网步进（度）")
    c.add_argument("--el-min", type=float, default=-90.0)
    c.add_argument("--el-max", type=float, default=90.0)
    c.add_argument("--out", default=None, help="可选 JSON 输出路径")

    args = ap.parse_args(argv)
    if args.cmd == "build":
        if args.dataset == "mit-kemar":
            res = build_mit_kemar(args.source, args.out,
                                  args.name or "MIT KEMAR compact (32 dir)",
                                  layout=args.layout)
        else:
            res = build_sadie_h3(args.source, args.out,
                                 args.name or "SADIE II H3 HRIR (32 dir)",
                                 layout=args.layout)
        print(json.dumps(res, ensure_ascii=False))
        return 0
    if args.cmd == "ahr1":
        prof = ac.load_profile_dir(args.profile)
        data = ac.write_ahr1(args.out, prof)
        print(json.dumps({"out": str(args.out), "bytes": len(data),
                          "directions": prof["count"], "taps": prof["taps"]}, ensure_ascii=False))
        return 0
    if args.cmd == "analyze":
        prof = ac.load_profile_dir(args.profile)
        analysis = analyze_profile(prof)
        ac.write_json(args.out_json, analysis)
        Path(args.out_svg).parent.mkdir(parents=True, exist_ok=True)
        Path(args.out_svg).write_text(render_report_svg(prof, analysis), encoding="utf-8")
        print(json.dumps({"json": str(args.out_json), "svg": str(args.out_svg),
                          "summary": analysis["summary"]}, ensure_ascii=False))
        return 0
    if args.cmd == "coverage":
        prof = ac.load_profile_dir(args.profile)
        cov = coverage_stats([(d["az"], d["el"]) for d in prof["directions"]],
                             step=args.step, el_min=args.el_min, el_max=args.el_max)
        cov["profile"] = str(args.profile)
        if args.out:
            ac.write_json(args.out, cov)
        print(json.dumps(cov, ensure_ascii=False))
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
