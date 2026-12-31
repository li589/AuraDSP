#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""spatial_bench.py — 空间音频导入/参数化模型基准与回归 CLI。

子命令：
  oracle     SADIE H3 SOFA → AuraDSP 方向映射后与同源 WAV 逐样本对照（需 h5py+numpy）
  sidecheck  多数据集 SOFA 抽样 32 方向，做左右耳线索符号回归（需 h5py+numpy）
  param-gap  密集 SOFA 实测 vs AuraDSP 参数化直达声模型：ITD/ILD 误差、频谱 LSD、
             前后频谱对比，输出 JSON + SVG（需 h5py+numpy）
  calibrate  参数化模型受控标定：只调远耳增益、远耳低通截止、后向耳廓衰减三个自由度，
             在密集 SOFA 上网格搜索并输出标定前后对比（需 h5py+numpy）

参数化模型参照实现（与 engine/dsp/dsp_spatial.cpp、spatial_math.{h,cpp} 同源）：
  ITD = r/c·(θ+sinθ), r=0.0875m, c=343m/s
  远耳：farGain = 1 − (1−10^(−far_gain_db/20))·clamp(|az|/90)
        一阶低通 fc = clamp(8000 − (8000−far_lp_min_hz)·clamp(|az|/110), 1500, 8000)
  耳廓：两级 RBJ peaking（Q=1.1 的 8.2/10.5kHz 前后向，增益 2.2−rear_atten_db·rear−farWeight；
        Q=2.0 的 7.2kHz±2.6kHz 仰角）
  仅评估直达声（room=0/mix=1），范围 |az|≤150°、|el|≤10°（避开 ±180° 对称混合）。

用法：
  python tools/run.py spatial-bench oracle
  python tools/run.py spatial-bench sidecheck
  python tools/run.py spatial-bench param-gap
  python tools/run.py spatial-bench calibrate
"""
from __future__ import annotations

import argparse
import cmath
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
import hrir_tools as hrir  # noqa: E402
import sofa_convert as sc  # noqa: E402

DEFAULT_SOURCE = ROOT / "test" / "data" / "Spatial Sound Test Audio"
DEFAULT_DATA_DIR = ROOT / "tools" / "data" / "spatial_audio"

# 与 engine/dsp/spatial/spatial_math.{h,cpp} 保持同值
HEAD_RADIUS = 0.0875
SOUND_SPEED = 343.0

# 参数化直达声模型的可调参数（与引擎常量一一对应；默认值 = 当前引擎实现，
# 2026-12-31 标定后：far_gain 10 dB、far_lp_min 5000 Hz、rear_atten 0 dB）
DEFAULT_MODEL = {
    "far_gain_db": 10.0,       # 90° 远耳增益衰减（kSpatFarGainDb）
    "far_lp_min_hz": 5000.0,   # ≥110° 远耳一阶低通截止（kSpatFarLpMinHz）
    "rear_atten_db": 0.0,      # 后向耳廓峰衰减 dB（kSpatRearAttenDb）
}

# 标定网格（只在物理合理范围内搜索，避免过拟合单套数据）
CALIB_GRID = {
    "far_gain_db": [3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0],
    "far_lp_min_hz": [1500.0, 1750.0, 2000.0, 2250.0, 2500.0, 2750.0, 3000.0,
                      3250.0, 3500.0, 3750.0, 4000.0, 4250.0, 4500.0, 4750.0,
                      5000.0, 5250.0, 5500.0, 5750.0, 6000.0],
    "rear_atten_db": [0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 4.5,
                      5.0, 5.5, 6.0, 6.5, 7.0, 7.5, 8.0, 8.5],
}

# 参数化模型基准用数据集（相对 Spatial Sound Test Audio 路径）
PARAM_DATASETS = [
    ("HUTUBS pp10 measured", "04_HUTUBS_CC-BY-4.0/HRIRs/pp10_HRIRs_measured.sofa"),
    ("HUTUBS pp10 simulated", "04_HUTUBS_CC-BY-4.0/HRIRs/pp10_HRIRs_simulated.sofa"),
    ("Meta SS2 human AKO536081622", "03_Meta_SS2_CC-BY-4.0/HRIRs_Human/AKO536081622_1_processed.sofa"),
    ("Meta SS2 mannequin HATS1", "03_Meta_SS2_CC-BY-4.0/SOFA_Mannequins/HATS051123_1_processed.sofa"),
    ("SADIE II H4", "01_SADIE_II_Apache-2.0/SOFA_Human_Subjects/H4_HRIR_SOFA/H4_44K_16bit_256tap_FIR_SOFA.sofa"),
    ("SONICOM P0001 48k FreeFieldComp", "05_SONICOM_MIT/P0001/HRTF/HRTF/48kHz/P0001_FreeFieldComp_48kHz.sofa"),
    ("MIT KEMAR normal pinna", "02_MIT_KEMAR_Permissive/SOFA/mit_kemar_normal_pinna.sofa"),
    ("TH Koeln KU100 CIRC360", "06_TH_Koeln_KU100_CC-BY-SA/FarField/HRIR_CIRC360.sofa"),
]

SIDECHECK_DATASETS = [
    ("HUTUBS pp10 measured", "04_HUTUBS_CC-BY-4.0/HRIRs/pp10_HRIRs_measured.sofa"),
    ("HUTUBS pp10 simulated", "04_HUTUBS_CC-BY-4.0/HRIRs/pp10_HRIRs_simulated.sofa"),
    ("Meta SS2 human AKO536081622", "03_Meta_SS2_CC-BY-4.0/HRIRs_Human/AKO536081622_1_processed.sofa"),
    ("Meta SS2 mannequin HATS1", "03_Meta_SS2_CC-BY-4.0/SOFA_Mannequins/HATS051123_1_processed.sofa"),
    ("SADIE II H3 44k", "01_SADIE_II_Apache-2.0/WAV_Sample_Subject_H3/H3/H3_HRIR_SOFA/H3_44K_16bit_256tap_FIR_SOFA.sofa"),
    ("SADIE II H4 44k", "01_SADIE_II_Apache-2.0/SOFA_Human_Subjects/H4_HRIR_SOFA/H4_44K_16bit_256tap_FIR_SOFA.sofa"),
    ("SONICOM p0001 (2022)", "05_SONICOM_MIT/SOFA_Sample_Subjects/p0001.sofa"),
    ("SONICOM P0001 48k FreeFieldComp", "05_SONICOM_MIT/P0001/HRTF/HRTF/48kHz/P0001_FreeFieldComp_48kHz.sofa"),
    ("MIT KEMAR normal pinna", "02_MIT_KEMAR_Permissive/SOFA/mit_kemar_normal_pinna.sofa"),
    ("TH Koeln KU100 CIRC360", "06_TH_Koeln_KU100_CC-BY-SA/FarField/HRIR_CIRC360.sofa"),
]


# --------------------------------------------------------------------------
# 参数化直达声模型（Python 参照实现）
# --------------------------------------------------------------------------
def _model(params=None):
    m = dict(DEFAULT_MODEL)
    if params:
        m.update(params)
    return m


def engine_itd_ms(az_abs_deg):
    folded = min(abs(az_abs_deg), 180.0 - abs(az_abs_deg))
    th = math.radians(folded)
    return HEAD_RADIUS / SOUND_SPEED * (th + math.sin(th)) * 1000.0


def engine_far_ear_fc(az_abs_deg, params=None):
    p = _model(params)
    ax2 = max(0.0, min(1.0, abs(az_abs_deg) / 110.0))
    fc_min = max(1500.0, min(8000.0, float(p["far_lp_min_hz"])))
    return max(1500.0, min(8000.0, 8000.0 - (8000.0 - fc_min) * ax2))


def engine_far_gain_slope(params=None):
    p = _model(params)
    return 1.0 - 10.0 ** (-float(p["far_gain_db"]) / 20.0)


def engine_far_gain(az_abs_deg, params=None):
    ax = max(0.0, min(1.0, abs(az_abs_deg) / 90.0))
    return 1.0 - engine_far_gain_slope(params) * ax


def engine_ild_db(az_abs_deg, fs, params=None):
    """理论宽带 ILD（近耳 - 远耳）：farGain + 一阶低通白噪声能量衰减（忽略 pinna
    与折叠对称混合；|az|<0.5° 无远耳返回 0；|az|<30° 的对称混合区不进 ILD 误差统计）。"""
    if abs(az_abs_deg) < 0.5:
        return 0.0
    fc = engine_far_ear_fc(az_abs_deg, params)
    a = 1.0 - math.exp(-2.0 * math.pi * fc / fs)
    lp_power = a / (2.0 - a) if a > 0 else 0.0
    g = engine_far_gain(az_abs_deg, params)
    return -20.0 * math.log10(max(g, 1e-9)) - 10.0 * math.log10(max(lp_power, 1e-12))


def _peaking_H(freqs, fs, fc, q, dbg):
    fc = max(20.0, min(fc, fs * 0.45))
    w0 = 2.0 * math.pi * fc / fs
    c = math.cos(w0)
    s = math.sin(w0)
    a = 10.0 ** (dbg / 40.0)
    alpha = s / (2.0 * q)
    a0 = 1.0 + alpha / a
    b0 = (1.0 + alpha * a) / a0
    b1 = (-2.0 * c) / a0
    b2 = (1.0 - alpha * a) / a0
    a1 = (-2.0 * c) / a0
    a2 = (1.0 - alpha / a) / a0
    out = []
    for f in freqs:
        w = 2.0 * math.pi * f / fs
        z1 = cmath.exp(-1j * w)
        z2 = z1 * z1
        out.append((b0 + b1 * z1 + b2 * z2) / (1.0 + a1 * z1 + a2 * z2))
    return out


def _pinna_params(az_abs_deg, far_weight, params=None):
    p = _model(params)
    t = max(0.0, min(1.0, (abs(az_abs_deg) - 75.0) / 30.0))
    rear = t * t * (3.0 - 2.0 * t)
    fc = 8200.0 + 2300.0 * rear
    g = 2.2 - float(p["rear_atten_db"]) * rear - max(0.0, min(1.0, far_weight))
    return fc, g


def engine_direct_mag(freqs, fs, az_deg, elev_deg=0.0, params=None):
    """返回参数化直达声左右耳幅度（同为与 freqs 对齐的幅度列表，不含公共增益）。"""
    az_abs = abs(az_deg)
    ev_s = max(-1.0, min(1.0, elev_deg / 30.0))
    fc1 = 7200.0 + 2600.0 * ev_s
    g1 = -2.2 * (0.7 + 0.3 * abs(ev_s))
    elev_h = _peaking_H(freqs, fs, fc1, 2.0, g1)
    lateral = abs(math.sin(math.radians(az_deg)))
    near_r = 0.5 + 0.5 * math.sin(math.radians(az_deg))
    far_is_left = near_r > 0.5
    n = len(freqs)
    left = [0j] * n
    right = [0j] * n
    for ear in (0, 1):
        far_weight = 0.0
        is_far = False
        if abs(az_deg) >= 0.5:
            is_far = (ear == 0) == far_is_left
            far_weight = lateral if is_far else 0.0
        fc0, g0 = _pinna_params(az_abs, far_weight, params)
        p_h = _peaking_H(freqs, fs, fc0, 1.1, g0)
        acc = [p_h[i] * elev_h[i] for i in range(n)]
        if is_far:
            g = engine_far_gain(az_abs, params)
            fc_lp = engine_far_ear_fc(az_abs, params)
            a = 1.0 - math.exp(-2.0 * math.pi * fc_lp / fs)
            for i, f in enumerate(freqs):
                w = 2.0 * math.pi * f / fs
                lp = a / (1.0 - (1.0 - a) * cmath.exp(-1j * w))
                acc[i] = acc[i] * g * lp
        if ear == 0:
            left = acc
        else:
            right = acc
    # 与 dsp_spatial.cpp 一致的 ±180° 对称混合：folded<30° 时两耳向中值收敛
    folded = min(az_abs, 180.0 - az_abs)
    sym = 1.0 - max(0.0, min(1.0, folded / 30.0))
    if sym > 0.0:
        mid = [(left[i] + right[i]) * 0.5 for i in range(n)]
        left = [left[i] + (mid[i] - left[i]) * sym for i in range(n)]
        right = [right[i] + (mid[i] - right[i]) * sym for i in range(n)]
    return [abs(v) for v in left], [abs(v) for v in right]


# --------------------------------------------------------------------------
# 通用：密集 SOFA 读取 + 测量
# --------------------------------------------------------------------------
def _require_h5py():
    deps, err = sc._deps()
    if deps is None:
        print("此基准需要 h5py + numpy（SOFA/HDF5）。请改用项目 toolchain.local.json 配置的\n"
              "Python 3.12 解释器运行：<project_python> tools/run.py spatial-bench ...\n"
              + sc.INSTALL_HINT, file=sys.stderr)
        print(f"导入失败: {err}", file=sys.stderr)
        return None
    return deps


def _load_sofa(path):
    """→ (ir ndarray(M,2,N), fs, azs list[aura], els list)"""
    h5py, np = _require_h5py()
    with h5py.File(path, "r") as f:
        ir = np.asarray(sc._find_dataset(f, ["Data/IR", "Data.IR"]), dtype=float)
        sr = int(np.asarray(sc._find_dataset(f, ["Data/SamplingRate", "Data.SamplingRate"])[()])
                 .reshape(-1)[0])
        sp = np.asarray(sc._find_dataset(
            f, ["Data/SourcePosition", "Data.SourcePosition", "SourcePosition"]))
        sp_ds = sc._find_dataset(
            f, ["Data/SourcePosition", "Data.SourcePosition", "SourcePosition"])
        sp_type = sc._attr_str(sp_ds.attrs.get("Type"), "cartesian")
        angles = sc._source_angles(sp, sp_type)
    azs = [sc._wrap_az(-az_s) for az_s, _ in angles]
    els = [el for _, el in angles]
    return ir, sr, azs, els


def _measure_lr(left, right, fs):
    """onset ITD（ms，正=左耳领先）与 RMS ILD（dB，正=左耳更响）。"""
    def onset(x):
        m = max((abs(v) for v in x), default=0.0)
        if m <= 0:
            return -1
        thr = 0.2 * m
        for i, v in enumerate(x):
            if abs(v) >= thr:
                return i
        return -1
    ol, orr = onset(left), onset(right)
    itd = ((orr - ol) * 1000.0 / fs) if (ol >= 0 and orr >= 0) else 0.0
    rl = ac.rms(left)
    rr = ac.rms(right)
    ild = ac.db_amp(rl) - ac.db_amp(rr) if (rl > 0 and rr > 0) else 0.0
    return itd, ild


def _freqs_log(fmin=200.0, fmax=12000.0, points=24):
    return [fmin * (fmax / fmin) ** (i / (points - 1)) for i in range(points)]


def _measured_mag_db(ir_l, ir_r, fs, freqs):
    import numpy as np
    n = len(ir_l)
    nfft = 2048
    while nfft < n * 4:
        nfft <<= 1
    out = []
    for x in (ir_l, ir_r):
        buf = np.zeros(nfft, dtype=float)
        buf[:n] = x
        spec = np.abs(np.fft.rfft(buf)) / nfft
        freqs_bins = np.fft.rfftfreq(nfft, 1.0 / fs)
        mags = []
        for f in freqs:
            m = float(np.interp(f, freqs_bins, spec))
            mags.append(20.0 * math.log10(max(m, 1e-12)))
        out.append(mags)
    return out[0], out[1]


def _band_db(vals_db):
    # 对 dB 取功率平均（等价 10log10(mean(10^(db/10)))）
    if not vals_db:
        return 0.0
    p = sum(10.0 ** (v / 10.0) for v in vals_db) / len(vals_db)
    return 10.0 * math.log10(max(p, 1e-18))


# --------------------------------------------------------------------------
# 基准 1：SOFA↔WAV oracle（SADIE H3）
# --------------------------------------------------------------------------
def run_oracle(source_root=DEFAULT_SOURCE, out_path=None, wav_subdir=None):
    import re
    if _require_h5py() is None:
        return 2
    source_root = Path(source_root)
    sofa_path = (source_root / "01_SADIE_II_Apache-2.0" / "WAV_Sample_Subject_H3"
                 / "H3" / "H3_HRIR_SOFA" / "H3_44K_16bit_256tap_FIR_SOFA.sofa")
    wav_dir = Path(wav_subdir) if wav_subdir else (
        source_root / "01_SADIE_II_Apache-2.0" / "WAV_Sample_Subject_H3"
        / "H3" / "H3_HRIR_WAV" / "44K_16bit")
    if not sofa_path.is_file() or not wav_dir.is_dir():
        print(f"缺少 SADIE H3 44K 源文件:\n  {sofa_path}\n  {wav_dir}", file=sys.stderr)
        return 3
    ir, fs, azs, els = _load_sofa(sofa_path)
    cands = [(azs[i], els[i], i) for i in range(len(azs))]
    picked = hrir.select_farthest_dirs(cands, 32)
    pat = re.compile(r"^azi_(\d+(?:,\d+)?)_ele_(-?\d+(?:,\d+)?)\.wav$")
    wav_index = {}
    for p in wav_dir.glob("*.wav"):
        m = pat.match(p.name)
        if m:
            wav_index[(round(float(m.group(1).replace(",", ".")), 2),
                       round(float(m.group(2).replace(",", ".")), 2))] = p
    checked = 0
    maxdiff = 0.0
    mismatches = []
    missing = []
    for az_aura, el, idx in picked:
        az_s = (-az_aura) % 360.0
        key = (round(az_s, 2), round(el, 2))
        p = wav_index.get(key)
        if p is None:
            # 容差 0.11°，兼容 1 位小数命名
            for k, v in wav_index.items():
                if abs(k[1] - el) < 0.11 and abs(((k[0] - az_s + 180) % 360) - 180) < 0.11:
                    p = v
                    break
        if p is None:
            missing.append({"az_sofa": az_s, "el": el})
            continue
        wav = ac.read_wav(p)
        n = min(128, len(wav["samples"][0]), ir.shape[2])
        for ch in (0, 1):
            a = [float(v) for v in ir[idx, ch, :n]]
            b = wav["samples"][ch][:n]
            diff = max((abs(x - y) for x, y in zip(a, b)), default=0.0)
            maxdiff = max(maxdiff, diff)
            if diff > 1e-3:
                mismatches.append({"az": az_aura, "el": el, "channel": ch, "maxdiff": diff})
        checked += 1
    res = {
        "schema": 1,
        "generator": "tools/gen/spatial_audio/spatial_bench.py oracle",
        "source_sofa": sofa_path.relative_to(source_root).as_posix(),
        "wav_dir": wav_dir.as_posix(),
        "directions_selected": len(picked),
        "directions_checked": checked,
        "missing_wav": missing,
        "max_abs_diff": maxdiff,
        "tolerance": 1e-3,
        "pass": bool(checked == len(picked) and not mismatches and maxdiff <= 1e-3),
        "mismatches": mismatches[:10],
    }
    if out_path:
        ac.write_json(out_path, res)
    print(json.dumps(res, ensure_ascii=False))
    return 0 if res["pass"] else 1


# --------------------------------------------------------------------------
# 基准 2：多数据集 SOFA 方向符号 side-check
# --------------------------------------------------------------------------
def run_sidecheck(source_root=DEFAULT_SOURCE, out_path=None, max_dirs=32):
    if _require_h5py() is None:
        return 2
    source_root = Path(source_root)
    results = []
    all_ok = True
    for label, rel in SIDECHECK_DATASETS:
        p = source_root / rel
        if not p.is_file():
            results.append({"name": label, "path": rel, "error": "file missing"})
            all_ok = False
            continue
        ir, fs, azs, els = _load_sofa(p)
        cands = [(azs[i], els[i], i) for i in range(len(azs))]
        picked = hrir.select_farthest_dirs(cands, min(max_dirs, len(cands)))
        checked = consistent = 0
        for az, el, idx in picked:
            if abs(el) > 20 or not (45 <= abs(az) <= 150):
                continue
            taps = min(128, ir.shape[2])
            left = [float(v) for v in ir[idx, 0, :taps]]
            right = [float(v) for v in ir[idx, 1, :taps]]
            m = ac.estimate_itd_ild(left, right, fs)
            expect_left = az < 0
            ok = (m["itd_samples"] > 0 or (m["itd_samples"] == 0 and m["onset_itd_samples"] > 0)) \
                if expect_left else \
                (m["itd_samples"] < 0 or (m["itd_samples"] == 0 and m["onset_itd_samples"] < 0))
            checked += 1
            consistent += 1 if ok else 0
        ok_ds = checked > 0 and checked == consistent
        all_ok = all_ok and ok_ds
        results.append({"name": label, "path": rel, "sample_rate": fs, "dirs": len(azs),
                        "selected": len(picked), "checked": checked,
                        "consistent": consistent, "pass": ok_ds})
    res = {"schema": 1, "generator": "tools/gen/spatial_audio/spatial_bench.py sidecheck",
           "pass": all_ok, "datasets": results}
    if out_path:
        ac.write_json(out_path, res)
    print(json.dumps(res, ensure_ascii=False))
    return 0 if all_ok else 1


# --------------------------------------------------------------------------
# 基准 3：参数化模型 vs 密集实测（ITD / ILD / LSD / 前后对比）
# --------------------------------------------------------------------------
def analyze_dataset_param_gap(sofa_path, freqs, max_lsd_dirs=36):
    ir, fs, azs, els = _load_sofa(sofa_path)
    m_total, n_taps = ir.shape[0], ir.shape[2]
    # 1) 水平带内方位采样测 ITD/ILD
    horiz = [i for i in range(m_total) if abs(els[i]) <= 10.01 and abs(azs[i]) <= 150.01]
    if len(horiz) < 8:
        horiz = [i for i in range(m_total) if abs(els[i]) <= 30.01 and abs(azs[i]) <= 150.01]
    itd_errs = []
    ild_errs = []
    itd_pairs = []
    ild_pairs = []
    for i in horiz:
        taps = min(n_taps, 512)
        left = [float(v) for v in ir[i, 0, :taps]]
        right = [float(v) for v in ir[i, 1, :taps]]
        itd_m, ild_m = _measure_lr(left, right, fs)
        az_abs = abs(azs[i])
        itd_e = engine_itd_ms(az_abs)
        itd_errs.append(abs(abs(itd_m) - itd_e))
        itd_pairs.append((az_abs, abs(itd_m), itd_e))
        # |az|<30° 是引擎折叠对称混合区，解析 ILD（不含 sym）不适用 → 只比 ITD
        if az_abs >= 30.0:
            ild_e = engine_ild_db(az_abs, fs)
            ild_errs.append(abs(abs(ild_m) - ild_e))
            ild_pairs.append((az_abs, abs(ild_m), ild_e))
    def at_90(pairs):
        near = [p for p in pairs if 75.0 <= p[0] <= 105.0]
        if not near:
            near = sorted(pairs, key=lambda p: abs(p[0] - 90.0))[:3]
        return (round(sum(p[1] for p in near) / len(near), 3),
                round(sum(p[2] for p in near) / len(near), 3), len(near))
    itd90_m, itd90_e, itd90_n = at_90(itd_pairs)
    ild90_m, ild90_e, ild90_n = at_90(ild_pairs)

    # 2) 频谱 LSD（归一化平均电平差后，两耳合并）
    horiz_sorted = sorted(horiz, key=lambda i: azs[i])
    if len(horiz_sorted) > max_lsd_dirs:
        stride = len(horiz_sorted) / max_lsd_dirs
        picked_lsd = [horiz_sorted[int(k * stride)] for k in range(max_lsd_dirs)]
    else:
        picked_lsd = horiz_sorted
    lsd_vals = []
    for i in picked_lsd:
        ml, mr = _measured_mag_db(ir[i, 0], ir[i, 1], fs, freqs)
        el, er = engine_direct_mag(freqs, fs, azs[i], els[i])
        dl = [20.0 * math.log10(max(v, 1e-12)) for v in el]
        dr = [20.0 * math.log10(max(v, 1e-12)) for v in er]
        for m, e in ((ml, dl), (mr, dr)):
            diff = [a - b for a, b in zip(m, e)]
            mean = sum(diff) / len(diff)
            lsd_vals.append(math.sqrt(sum((d - mean) ** 2 for d in diff) / len(diff)))
    lsd_mean = sum(lsd_vals) / len(lsd_vals) if lsd_vals else None

    # 3) 前后频谱对比（4–12 kHz 带平均，左+右合并；包含 ±180° 方向）
    def band_contrast(target):
        dirs = [i for i in range(m_total) if abs(els[i]) <= 10.01 and target(azs[i])]
        if not dirs:
            return None, None
        vals = []
        for i in dirs[:24]:
            ml, mr = _measured_mag_db(ir[i, 0], ir[i, 1], fs, freqs)
            sel = [k for k, f in enumerate(freqs) if 4000.0 <= f <= 12000.0]
            vals.append(_band_db([ml[k] for k in sel] + [mr[k] for k in sel]))
        return (round(sum(vals) / len(vals), 2), len(dirs))

    front_m, front_n = band_contrast(lambda a: abs(a) <= 15.0)
    rear_m, rear_n = band_contrast(lambda a: abs(a) >= 165.0)
    sel_band = [k for k, f in enumerate(freqs) if 4000.0 <= f <= 12000.0]
    ef_l, ef_r = engine_direct_mag(freqs, fs, 0.0, 0.0)
    eb_l, eb_r = engine_direct_mag(freqs, fs, 180.0, 0.0)
    fb_engine = None
    if sel_band:
        fb_engine = {
            "front_4_12k_db": round(_band_db(
                [20.0 * math.log10(max(ef_l[k], 1e-12)) for k in sel_band] +
                [20.0 * math.log10(max(ef_r[k], 1e-12)) for k in sel_band]), 2),
            "rear_4_12k_db": round(_band_db(
                [20.0 * math.log10(max(eb_l[k], 1e-12)) for k in sel_band] +
                [20.0 * math.log10(max(eb_r[k], 1e-12)) for k in sel_band]), 2),
        }
        fb_engine["front_minus_rear_db"] = round(
            fb_engine["front_4_12k_db"] - fb_engine["rear_4_12k_db"], 2)

    return {
        "sample_rate": fs,
        "irs": m_total,
        "taps": n_taps,
        "horizontal_dirs": len(horiz),
        "itd": {
            "mae_ms": round(sum(itd_errs) / len(itd_errs), 4) if itd_errs else None,
            "max_err_ms": round(max(itd_errs), 4) if itd_errs else None,
            "measured_at_90_ms": itd90_m, "engine_at_90_ms": itd90_e,
            "n_near_90": itd90_n,
        },
        "ild": {
            "mae_db": round(sum(ild_errs) / len(ild_errs), 2) if ild_errs else None,
            "max_err_db": round(max(ild_errs), 2) if ild_errs else None,
            "measured_at_90_db": ild90_m, "engine_at_90_db": ild90_e,
            "n_near_90": ild90_n,
        },
        "spectral_lsd_db": round(lsd_mean, 2) if lsd_mean is not None else None,
        "lsd_dirs": len(picked_lsd),
        "front_back_4_12k": {
            "measured_front_db": front_m, "measured_rear_db": rear_m,
            "front_dirs": front_n, "rear_dirs": rear_n,
            "measured_front_minus_rear_db": (round(front_m - rear_m, 2)
                                             if front_m is not None and rear_m is not None else None),
            "engine": fb_engine,
        },
    }


def render_param_svg(doc, out_path):
    ds = doc["datasets"]
    W = 1200
    H = 120 + 64 * len(ds) + 80
    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="Segoe UI, Arial, sans-serif">',
             f'<rect width="{W}" height="{H}" fill="#fff"/>',
             f'<text x="20" y="28" font-size="16" font-weight="bold" fill="#111">Parametric HRTF model vs dense measured SOFA — per-dataset gaps</text>',
             f'<text x="20" y="48" font-size="11" fill="#555">bars: measured vs engine. Blue=measured @|az|=90°, Red=engine formula. Right columns: ITD MAE, ILD MAE, spectral LSD.</text>']
    x0 = 250
    maxv = 24.0
    scale = 520.0 / maxv
    for k, d in enumerate(ds):
        y = 80 + k * 64
        r = d.get("result", {})
        if not r:
            parts.append(f'<text x="20" y="{y + 16}" font-size="11" fill="#b00">{ac.xml_escape(d.get("name", ""))}: {ac.xml_escape(d.get("error", "n/a"))}</text>')
            continue
        parts.append(f'<text x="20" y="{y + 14}" font-size="11" fill="#111">{ac.xml_escape(d["name"])}</text>')
        parts.append(f'<text x="20" y="{y + 30}" font-size="9" fill="#666">@{r["sample_rate"]}Hz {r["irs"]} dirs / taps {r["taps"]}</text>')
        m90 = r["ild"]["measured_at_90_db"] or 0.0
        e90 = r["ild"]["engine_at_90_db"] or 0.0
        parts.append(f'<rect x="{x0}" y="{y + 4}" width="{max(0.0, m90) * scale:.1f}" height="10" fill="#1f77b4"/>')
        parts.append(f'<rect x="{x0}" y="{y + 16}" width="{max(0.0, e90) * scale:.1f}" height="10" fill="#d62728"/>')
        parts.append(f'<text x="{x0 + max(m90, e90) * scale + 6:.1f}" y="{y + 14}" font-size="10" fill="#111">ILD90 meas {m90:.1f} / eng {e90:.1f} dB</text>')
        parts.append(f'<text x="{x0}" y="{y + 44}" font-size="10" fill="#333">ITD MAE {r["itd"]["mae_ms"]:.3f} ms · ILD MAE {r["ild"]["mae_db"]:.2f} dB · LSD {r["spectral_lsd_db"]:.2f} dB</text>')
    parts.append(f'<text x="{x0}" y="{H - 16}" font-size="10" fill="#666">ILD @|az|=90° bar scale 0–{maxv:.0f} dB (x {scale:.1f} px/dB)</text>')
    parts.append("</svg>")
    Path(out_path).parent.mkdir(parents=True, exist_ok=True)
    Path(out_path).write_text("\n".join(parts), encoding="utf-8")


def run_param_gap(source_root=DEFAULT_SOURCE, out_path=None, svg_path=None):
    if _require_h5py() is None:
        return 2
    source_root = Path(source_root)
    freqs = _freqs_log()
    datasets = []
    for name, rel in PARAM_DATASETS:
        p = source_root / rel
        if not p.is_file():
            datasets.append({"name": name, "path": rel, "error": "file missing"})
            continue
        try:
            res = analyze_dataset_param_gap(p, freqs)
            datasets.append({"name": name, "path": rel, "result": res})
        except Exception as exc:  # noqa: BLE001
            datasets.append({"name": name, "path": rel, "error": f"{type(exc).__name__}: {exc}"})
    doc = {
        "schema": 1,
        "generator": "tools/gen/spatial_audio/spatial_bench.py param-gap",
        "model": "AuraDSP parametric direct path (spatial_math/itd/far-ear/pinna formulas, room=0)",
        "engine_model": dict(DEFAULT_MODEL),
        "scope": "|az|<=150 deg, |el|<=10 deg; onset(20%) ITD; RMS ILD (|az|>=30 deg); "
                 "LSD 200-12000Hz log grid 24pt; front-back 4-12k with symmetric-mix at rear",
        "freqs_hz": [round(f, 1) for f in freqs],
        "datasets": datasets,
    }
    if out_path:
        ac.write_json(out_path, doc)
    if svg_path:
        render_param_svg(doc, svg_path)
    print(json.dumps({"out": str(out_path) if out_path else None,
                      "svg": str(svg_path) if svg_path else None,
                      "datasets": [{ "name": d["name"],
                                     "error": d.get("error"),
                                     "ild90": (d.get("result", {}).get("ild") or {}).get("measured_at_90_db"),
                                     "ild90_eng": (d.get("result", {}).get("ild") or {}).get("engine_at_90_db"),
                                     "itd_mae": (d.get("result", {}).get("itd") or {}).get("mae_ms"),
                                     "ild_mae": (d.get("result", {}).get("ild") or {}).get("mae_db"),
                                     "lsd": d.get("result", {}).get("spectral_lsd_db")}
                                    for d in datasets]}, ensure_ascii=False))
    return 0


# --------------------------------------------------------------------------
# 基准 4：受控参数标定（远耳增益 / 远耳低通 / 后向耳廓衰减）
# --------------------------------------------------------------------------
def _collect_calib_measurements(sofa_path, freqs, max_lsd_dirs=12):
    """一次性提取与参数无关的实测数据；随后每个参数组合只做轻量模型评估。"""
    ir, fs, azs, els = _load_sofa(sofa_path)
    m_total, n_taps = ir.shape[0], ir.shape[2]
    horiz = [i for i in range(m_total) if abs(els[i]) <= 10.01 and abs(azs[i]) <= 150.01]
    if len(horiz) < 8:
        horiz = [i for i in range(m_total) if abs(els[i]) <= 30.01 and abs(azs[i]) <= 150.01]
    horiz_rows = []
    for i in horiz:
        taps = min(n_taps, 512)
        left = [float(v) for v in ir[i, 0, :taps]]
        right = [float(v) for v in ir[i, 1, :taps]]
        itd_m, ild_m = _measure_lr(left, right, fs)
        horiz_rows.append({"az_abs": abs(azs[i]), "itd_m": abs(itd_m), "ild_m": abs(ild_m)})
    horiz_sorted = sorted(horiz, key=lambda i: azs[i])
    if len(horiz_sorted) > max_lsd_dirs:
        stride = len(horiz_sorted) / max_lsd_dirs
        picked = [horiz_sorted[int(k * stride)] for k in range(max_lsd_dirs)]
    else:
        picked = horiz_sorted
    spec_rows = []
    for i in picked:
        ml, mr = _measured_mag_db(ir[i, 0], ir[i, 1], fs, freqs)
        spec_rows.append({"az": azs[i], "el": els[i], "ml": ml, "mr": mr})
    sel_band = [k for k, f in enumerate(freqs) if 4000.0 <= f <= 12000.0]

    def band_db(az_filter):
        dirs = [i for i in range(m_total) if abs(els[i]) <= 10.01 and az_filter(azs[i])]
        if not dirs:
            return None
        vals = []
        for i in dirs[:24]:
            ml, mr = _measured_mag_db(ir[i, 0], ir[i, 1], fs, freqs)
            vals.append(_band_db([ml[k] for k in sel_band] + [mr[k] for k in sel_band]))
        return sum(vals) / len(vals)

    front_m = band_db(lambda a: abs(a) <= 15.0)
    rear_m = band_db(lambda a: abs(a) >= 165.0)
    fb_measured = (front_m - rear_m) if (front_m is not None and rear_m is not None) else None
    return {
        "fs": fs, "irs": m_total, "taps": n_taps, "freqs": freqs, "sel_band": sel_band,
        "horiz": horiz_rows, "spec": spec_rows,
        "fb_measured": fb_measured,
        "caches": {"elev": {}, "pinna": {}, "lp": {}},
    }


def _peaking_mag_db(freqs, fs, fc, q, dbg):
    h = _peaking_H(freqs, fs, fc, q, dbg)
    return [20.0 * math.log10(max(abs(v), 1e-12)) for v in h]


def _lp_mag_db(freqs, fs, fc):
    a = 1.0 - math.exp(-2.0 * math.pi * fc / fs)
    out = []
    for f in freqs:
        w = 2.0 * math.pi * f / fs
        lp = a / (1.0 - (1.0 - a) * cmath.exp(-1j * w))
        out.append(20.0 * math.log10(max(abs(lp), 1e-12)))
    return out


def _model_spec_db(freqs, fs, az, el, params, caches):
    """参数化模型幅频（dB，与 engine_direct_mag 等价），按参数无关项缓存。
    |az|<30°（或 >150°）落在引擎折叠对称混合区，幅频分解不适用，直接走参考实现。"""
    folded = min(abs(az), 180.0 - abs(az))
    if folded < 30.0:
        l_c, r_c = engine_direct_mag(freqs, fs, az, el, params)
        return ([20.0 * math.log10(max(v, 1e-12)) for v in l_c],
                [20.0 * math.log10(max(v, 1e-12)) for v in r_c])
    p = _model(params)
    az_abs = abs(az)
    ev_s = max(-1.0, min(1.0, el / 30.0))
    elev_key = round(ev_s, 4)
    elev = caches["elev"].get(elev_key)
    if elev is None:
        elev = _peaking_mag_db(freqs, fs, 7200.0 + 2600.0 * ev_s, 2.0,
                               -2.2 * (0.7 + 0.3 * abs(ev_s)))
        caches["elev"][elev_key] = elev
    lateral = abs(math.sin(math.radians(az)))
    near_r = 0.5 + 0.5 * math.sin(math.radians(az))
    far_is_left = near_r > 0.5
    ears = []
    for ear in (0, 1):
        is_far = False
        fw = 0.0
        if abs(az) >= 0.5:
            is_far = (ear == 0) == far_is_left
            fw = lateral if is_far else 0.0
        fc0, g0 = _pinna_params(az_abs, fw, p)
        pkey = (round(fc0, 1), round(g0, 3))
        pinna = caches["pinna"].get(pkey)
        if pinna is None:
            pinna = _peaking_mag_db(freqs, fs, fc0, 1.1, g0)
            caches["pinna"][pkey] = pinna
        vals = [pinna[k] + elev[k] for k in range(len(freqs))]
        if is_far:
            gdb = 20.0 * math.log10(max(engine_far_gain(az_abs, p), 1e-12))
            fc_lp = engine_far_ear_fc(az_abs, p)
            lp_key = round(fc_lp, 1)
            lp = caches["lp"].get(lp_key)
            if lp is None:
                lp = _lp_mag_db(freqs, fs, fc_lp)
                caches["lp"][lp_key] = lp
            vals = [vals[k] + gdb + lp[k] for k in range(len(freqs))]
        ears.append(vals)
    return ears[0], ears[1]


def _eval_dataset(meas, params):
    fs = meas["fs"]
    freqs = meas["freqs"]
    caches = meas["caches"]
    itd_errs, ild_errs = [], []
    for r in meas["horiz"]:
        az_abs = r["az_abs"]
        itd_errs.append(abs(r["itd_m"] - engine_itd_ms(az_abs)))
        # |az|<30° 引擎会把两耳向中值混合（sym），解析 ILD 模型不涵盖该区
        if az_abs >= 30.0:
            ild_errs.append(abs(r["ild_m"] - engine_ild_db(az_abs, fs, params)))
    lsd_vals = []
    for r in meas["spec"]:
        ml, mr = _model_spec_db(freqs, fs, r["az"], r["el"], params, caches)
        for m_db, e_db in ((r["ml"], ml), (r["mr"], mr)):
            diff = [a - b for a, b in zip(m_db, e_db)]
            mean = sum(diff) / len(diff)
            lsd_vals.append(math.sqrt(sum((d - mean) ** 2 for d in diff) / len(diff)))
    sel = meas["sel_band"]
    ef_l, ef_r = engine_direct_mag(freqs, fs, 0.0, 0.0, params)
    eb_l, eb_r = engine_direct_mag(freqs, fs, 180.0, 0.0, params)
    fb_engine = None
    fb_err = None
    if sel and meas["fb_measured"] is not None:
        fr = _band_db([20.0 * math.log10(max(ef_l[k], 1e-12)) for k in sel] +
                      [20.0 * math.log10(max(ef_r[k], 1e-12)) for k in sel])
        rr = _band_db([20.0 * math.log10(max(eb_l[k], 1e-12)) for k in sel] +
                      [20.0 * math.log10(max(eb_r[k], 1e-12)) for k in sel])
        fb_engine = fr - rr
        fb_err = abs(meas["fb_measured"] - fb_engine)
    return {
        "itd_mae_ms": round(sum(itd_errs) / len(itd_errs), 4),
        "ild_mae_db": round(sum(ild_errs) / len(ild_errs), 3),
        "lsd_db": round(sum(lsd_vals) / len(lsd_vals), 3),
        "fb_measured_db": round(meas["fb_measured"], 2) if meas["fb_measured"] is not None else None,
        "fb_engine_db": round(fb_engine, 2) if fb_engine is not None else None,
        "fb_err_db": round(fb_err, 3) if fb_err is not None else None,
    }


def _eval_params(datasets, params):
    per = []
    for d in datasets:
        row = _eval_dataset(d["meas"], params)
        row["name"] = d["name"]
        per.append(row)
    n = len(per)
    ild = sum(r["ild_mae_db"] for r in per) / n
    lsd = sum(r["lsd_db"] for r in per) / n
    fb = sum(r["fb_err_db"] for r in per if r["fb_err_db"] is not None)
    fb_n = sum(1 for r in per if r["fb_err_db"] is not None) or 1
    fb /= fb_n
    itd = sum(r["itd_mae_ms"] for r in per) / n
    return {
        "score": round(ild + lsd + fb, 3),
        "ild_mae_db": round(ild, 3),
        "lsd_db": round(lsd, 3),
        "fb_err_db": round(fb, 3),
        "itd_mae_ms": round(itd, 4),
        "datasets": per,
    }


def render_calibration_svg(doc, out_path):
    ds = doc["datasets"]
    W = 1180
    H = 110 + 56 * len(ds) + 60
    parts = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="Segoe UI, Arial, sans-serif">',
        f'<rect width="{W}" height="{H}" fill="#fff"/>',
        f'<text x="20" y="28" font-size="16" font-weight="bold" fill="#111">Parametric HRTF calibration — grid search over far-ear gain / far LP / rear attenuation</text>',
        f'<text x="20" y="48" font-size="11" fill="#555">score = ILD MAE + spectral LSD + |front-back error| (mean over 8 dense SOFA datasets, dB). Red = before, Green = calibrated.</text>',
    ]
    x0 = 300
    maxv = 20.0
    scale = 640.0 / maxv
    for k, d in enumerate(ds):
        y = 84 + k * 56
        b = d["before"]
        a = d["after"]
        b_score = d["score_before"]
        a_score = d["score_after"]
        parts.append(f'<text x="20" y="{y + 14}" font-size="11" fill="#111">{ac.xml_escape(d["name"])}</text>')
        parts.append(f'<text x="20" y="{y + 30}" font-size="9" fill="#666">ILD MAE / LSD / FB err (dB)</text>')
        parts.append(f'<rect x="{x0}" y="{y + 2}" width="{max(0.0, b_score) * scale:.1f}" height="11" fill="#d62728" opacity="0.85"/>')
        parts.append(f'<rect x="{x0}" y="{y + 16}" width="{max(0.0, a_score) * scale:.1f}" height="11" fill="#2ca02c" opacity="0.85"/>')
        parts.append(f'<text x="{x0 + max(b_score, a_score) * scale + 8:.1f}" y="{y + 12}" font-size="10" fill="#111">before {b_score:.2f} ({b["ild_mae_db"]:.2f}/{b["lsd_db"]:.2f}/{b["fb_err_db"]:.2f})</text>')
        parts.append(f'<text x="{x0 + max(b_score, a_score) * scale + 8:.1f}" y="{y + 26}" font-size="10" fill="#111">after {a_score:.2f} ({a["ild_mae_db"]:.2f}/{a["lsd_db"]:.2f}/{a["fb_err_db"]:.2f})</text>')
    parts.append(f'<text x="{x0}" y="{H - 18}" font-size="10" fill="#666">bar scale 0–{maxv:.0f} dB (x {scale:.1f} px/dB)</text>')
    parts.append("</svg>")
    Path(out_path).parent.mkdir(parents=True, exist_ok=True)
    Path(out_path).write_text("\n".join(parts), encoding="utf-8")


def run_calibrate(source_root=DEFAULT_SOURCE, out_path=None, svg_path=None, lsd_dirs=12,
                  baseline=None):
    if _require_h5py() is None:
        return 2
    import itertools
    source_root = Path(source_root)
    freqs = _freqs_log()
    datasets = []
    for name, rel in PARAM_DATASETS:
        p = source_root / rel
        if not p.is_file():
            print(f"跳过（文件缺失）: {name} -> {rel}", file=sys.stderr)
            continue
        datasets.append({"name": name, "path": rel,
                         "meas": _collect_calib_measurements(p, freqs, lsd_dirs)})
    if len(datasets) < 2:
        print("可用数据集不足，无法标定", file=sys.stderr)
        return 3
    keys = ["far_gain_db", "far_lp_min_hz", "rear_atten_db"]
    baseline_model = _model(baseline)
    before = _eval_params(datasets, baseline_model)
    leaderboard = []
    for combo in itertools.product(*(CALIB_GRID[k] for k in keys)):
        params = dict(zip(keys, combo))
        res = _eval_params(datasets, params)
        leaderboard.append({"params": params, "score": res["score"],
                            "ild_mae_db": res["ild_mae_db"], "lsd_db": res["lsd_db"],
                            "fb_err_db": res["fb_err_db"]})
    leaderboard.sort(key=lambda r: r["score"])
    best = leaderboard[0]
    best_params = dict(best["params"])
    after = _eval_params(datasets, best_params)

    # 敏感性：固定其余两维，逐值扫描每一维
    sensitivity = {}
    for key in keys:
        rows = []
        for v in CALIB_GRID[key]:
            params = dict(best_params)
            params[key] = v
            res = _eval_params(datasets, params)
            rows.append({"value": v, "score": res["score"],
                         "ild_mae_db": res["ild_mae_db"], "lsd_db": res["lsd_db"],
                         "fb_err_db": res["fb_err_db"]})
        sensitivity[key] = rows

    # 每个数据集从默认到最优是否改善
    by_name_after = {r["name"]: r for r in after["datasets"]}
    per_ds = []
    improved = 0
    for row in before["datasets"]:
        a = by_name_after[row["name"]]
        b_score = row["ild_mae_db"] + row["lsd_db"] + (row["fb_err_db"] or 0.0)
        a_score = a["ild_mae_db"] + a["lsd_db"] + (a["fb_err_db"] or 0.0)
        if a_score < b_score:
            improved += 1
        per_ds.append({"name": row["name"], "before": row, "after": a,
                       "score_before": round(b_score, 3), "score_after": round(a_score, 3)})

    doc = {
        "schema": 1,
        "generator": "tools/gen/spatial_audio/spatial_bench.py calibrate",
        "objective": "score = mean_dataset(ILD MAE dB) + mean_dataset(spectral LSD dB) + mean_dataset(|front-back 4-12k err| dB)",
        "scope": "|az|<=150 deg, |el|<=10 deg; direct path only (room=0/mix=1); ITD not tuned; "
                 "ILD MAE excludes |az|<30 deg engine symmetry-mix zone",
        "baseline_model": baseline_model,
        "grid": CALIB_GRID,
        "grid_points": len(leaderboard),
        "lsd_dirs_per_dataset": lsd_dirs,
        "before": before,
        "after": after,
        "chosen": best_params,
        "chosen_score": best["score"],
        "improvement": {
            "score": round(before["score"] - after["score"], 3),
            "ild_mae_db": round(before["ild_mae_db"] - after["ild_mae_db"], 3),
            "lsd_db": round(before["lsd_db"] - after["lsd_db"], 3),
            "fb_err_db": round(before["fb_err_db"] - after["fb_err_db"], 3),
            "datasets_improved": improved,
            "datasets_total": len(per_ds),
        },
        "datasets": per_ds,
        "leaderboard_top10": leaderboard[:10],
        "sensitivity": sensitivity,
    }
    if out_path:
        ac.write_json(out_path, doc)
    if svg_path:
        render_calibration_svg(doc, svg_path)
    print(json.dumps({"out": str(out_path) if out_path else None,
                      "svg": str(svg_path) if svg_path else None,
                      "chosen": best_params,
                      "before": {k: before[k] for k in ("score", "ild_mae_db", "lsd_db", "fb_err_db")},
                      "after": {k: after[k] for k in ("score", "ild_mae_db", "lsd_db", "fb_err_db")},
                      "improvement": doc["improvement"]}, ensure_ascii=False))
    return 0


# --------------------------------------------------------------------------
# CLI
# --------------------------------------------------------------------------
def main(argv=None):
    ap = argparse.ArgumentParser(description="空间音频导入/参数化基准")
    sub = ap.add_subparsers(dest="cmd", required=True)

    o = sub.add_parser("oracle", help="SADIE H3 SOFA↔WAV 逐样本对照")
    o.add_argument("--source", default=str(DEFAULT_SOURCE))
    o.add_argument("--wav-dir", default=None)
    o.add_argument("--out", default=str(DEFAULT_DATA_DIR / "oracle_sadie_h3.json"))

    s = sub.add_parser("sidecheck", help="多数据集 SOFA 左右耳线索符号回归")
    s.add_argument("--source", default=str(DEFAULT_SOURCE))
    s.add_argument("--max-dirs", type=int, default=32)
    s.add_argument("--out", default=str(DEFAULT_DATA_DIR / "sidecheck_datasets.json"))

    g = sub.add_parser("param-gap", help="参数化直达声模型 vs 密集 SOFA 偏差报告")
    g.add_argument("--source", default=str(DEFAULT_SOURCE))
    g.add_argument("--out", default=str(DEFAULT_DATA_DIR / "param_gap.json"))
    g.add_argument("--svg", default=str(DEFAULT_DATA_DIR / "param_gap.svg"))

    c = sub.add_parser("calibrate", help="远耳增益/低通/后向衰减网格标定")
    c.add_argument("--source", default=str(DEFAULT_SOURCE))
    c.add_argument("--out", default=str(DEFAULT_DATA_DIR / "calibration.json"))
    c.add_argument("--svg", default=str(DEFAULT_DATA_DIR / "calibration.svg"))
    c.add_argument("--lsd-dirs", type=int, default=12)

    args = ap.parse_args(argv)
    if args.cmd == "oracle":
        return run_oracle(args.source, args.out, args.wav_dir)
    if args.cmd == "sidecheck":
        return run_sidecheck(args.source, args.out, args.max_dirs)
    if args.cmd == "param-gap":
        return run_param_gap(args.source, args.out, args.svg)
    if args.cmd == "calibrate":
        return run_calibrate(args.source, args.out, args.svg, args.lsd_dirs)
    return 1


if __name__ == "__main__":
    sys.exit(main())
