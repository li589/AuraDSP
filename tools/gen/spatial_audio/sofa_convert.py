#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""sofa_convert.py — SOFA（SimpleFreeFieldHRIR 等）→ AuraDSP profile 转换器。

依赖 h5py + numpy（仅此工具需要；其余工具纯标准库）。当前解释器缺依赖时
给出明确安装/替代路径并以退出码 2 结束，不静默失败。

用法：
  python tools/run.py spatial-sofa --check
  python tools/run.py spatial-sofa <file.sofa> --out DIR [--taps 128]
         [--max-dirs 32] [--name NAME] [--trim-onset]

转换规则：
  - 读取 Data.IR（M×R×N，R=2，ch0=左耳）、Data.SamplingRate、SourcePosition。
  - SOFA 方位约定：x 前、y 左、z 上（逆时针为正，+90° = 左）。
    AuraDSP 引擎约定 az<0=左，因此 az_aura = -az_sofa；el 保持一致。
  - 超过 max-dirs 时用球面最远点采样（从正前方开始）挑选方向。
  - taps 取前 N 帧（默认 128）；--trim-onset 则按全局最小起始点统一裁剪
    （保留方向间相对 ITD）。
  - 输出 manifest.json + 双声道 WAV + README.txt（附来源与许可提醒）。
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

INSTALL_HINT = (
    "SOFA 是 HDF5 文件，需要 h5py 与 numpy。当前 Python 解释器缺少依赖：\n"
    "  python -m pip install h5py numpy\n"
    "若无法安装，可先用外部 sofa2wav/SOFAconv 导出双声道 WAV，再写 manifest.json "
    "（格式见 docs/10-架构/HRIR用户导入格式-2026-12-17.md）。"
)


def _wrap_az(az):
    a = (az + 180.0) % 360.0 - 180.0
    return 180.0 if a == -180.0 else a


def _deps():
    try:
        import h5py  # type: ignore
        import numpy  # type: ignore
    except Exception as exc:  # noqa: BLE001
        return None, str(exc)
    return (h5py, numpy), None


def _farthest_point_sample(azs, els, limit):
    """球面最远点采样：种子取最接近正前方的方向。"""
    if len(azs) <= limit:
        return list(range(len(azs)))

    def unit(az, el):
        a, e = math.radians(az), math.radians(el)
        return (math.cos(e) * math.cos(a), math.cos(e) * math.sin(a), math.sin(e))

    vecs = [unit(a, e) for a, e in zip(azs, els)]
    start = max(range(len(vecs)), key=lambda i: vecs[i][0])
    chosen = [start]
    mind = [2.0] * len(vecs)
    while len(chosen) < limit:
        ci = chosen[-1]
        cv = vecs[ci]
        best, bi = -1.0, -1
        for i, v in enumerate(vecs):
            dot = max(-1.0, min(1.0, cv[0] * v[0] + cv[1] * v[1] + cv[2] * v[2]))
            ang = math.acos(dot)
            if ang < mind[i]:
                mind[i] = ang
            if i not in chosen and mind[i] > best:
                best, bi = mind[i], i
        chosen.append(bi)
    return sorted(chosen)


def convert_sofa(sofa_path, out_dir, taps=128, max_dirs=32, name=None, trim_onset=False):
    deps, err = _deps()
    if deps is None:
        print(INSTALL_HINT, file=sys.stderr)
        print(f"导入失败: {err}", file=sys.stderr)
        return 2
    h5py, np = deps
    sofa_path = Path(sofa_path)
    with h5py.File(sofa_path, "r") as f:
        ir = np.asarray(f["Data/IR"])  # (M, R, N)
        sr = f["Data/SamplingRate"][()]
        sr = int(np.asarray(sr).reshape(-1)[0])
        if "Data/SourcePosition" in f:
            pos = np.asarray(f["Data/SourcePosition"])
        elif "SourcePosition" in f:
            pos = np.asarray(f["SourcePosition"])
        else:
            raise SystemExit("SOFA 缺少 SourcePosition，无法确定方向")
        try:
            attrs = dict(f.attrs)
        except Exception:  # noqa: BLE001
            attrs = {}
    if ir.ndim != 3 or ir.shape[1] != 2:
        raise SystemExit(f"仅支持双耳 IR（M×2×N），当前形状 {ir.shape}")
    azs, els = [], []
    for x, y, z in pos[: ir.shape[0]]:
        az = math.degrees(math.atan2(float(y), float(x)))
        el = math.degrees(math.atan2(float(z), math.hypot(float(x), float(y))))
        azs.append(_wrap_az(-az))  # SOFA +90=左 → AuraDSP 取负
        els.append(el)
    sel = _farthest_point_sample(azs, els, max_dirs)
    ir = ir[sel]
    azs = [azs[i] for i in sel]
    els = [els[i] for i in sel]
    offset = 0
    if trim_onset:
        onsets = []
        for i in range(len(azs)):
            for r in range(2):
                o = ac.first_onset(list(map(float, ir[i, r])))
                if o >= 0:
                    onsets.append(o)
        if onsets:
            offset = max(0, min(onsets) - 8)
    n = min(taps, ir.shape[2] - offset)
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    directions = []
    for idx, (az, el) in enumerate(zip(azs, els)):
        left = [float(v) for v in ir[idx, 0, offset:offset + n]]
        right = [float(v) for v in ir[idx, 1, offset:offset + n]]
        if len(left) < taps:
            left += [0.0] * (taps - len(left))
            right += [0.0] * (taps - len(right))
        fname = f"az{round(az, 2):g}_el{round(el, 2):g}.wav"
        ac.write_wav(out_dir / fname, [left[:taps], right[:taps]], sr, bits=16, fmt="pcm")
        directions.append({"az": round(az, 2), "el": round(el, 2), "file": fname})
    name = name or sofa_path.stem
    ac.write_json(out_dir / "manifest.json",
                  {"version": 1, "name": name, "taps": taps, "directions": directions})
    (out_dir / "README.txt").write_text(
        f"Converted from SOFA: {sofa_path.name}\n"
        f"Converter: tools/gen/spatial_audio/sofa_convert.py\n"
        "SOFA azimuth (+ = left) negated to AuraDSP azimuth (- = left).\n"
        "Check the source dataset license before redistributing this profile.\n",
        encoding="utf-8")
    prof = ac.load_profile_dir(out_dir)
    return {"out": str(out_dir), "count": prof["count"], "taps": prof["taps"],
            "sample_rate": prof["sample_rate"], "source": str(sofa_path)}


def main(argv=None):
    ap = argparse.ArgumentParser(description="SOFA → AuraDSP HRIR profile 转换器（需 h5py+numpy）")
    ap.add_argument("sofa", nargs="?", help="输入 .sofa 文件")
    ap.add_argument("--check", action="store_true", help="仅检查 h5py/numpy 依赖")
    ap.add_argument("--out", help="输出 profile 目录")
    ap.add_argument("--taps", type=int, default=128)
    ap.add_argument("--max-dirs", type=int, default=32)
    ap.add_argument("--name", default=None)
    ap.add_argument("--trim-onset", action="store_true")
    args = ap.parse_args(argv)
    deps, err = _deps()
    if args.check:
        print(json.dumps({"h5py_numpy": "available" if deps else "missing",
                          "detail": err}, ensure_ascii=False))
        return 0 if deps else 2
    if not args.sofa or not args.out:
        ap.error("需要 <file.sofa> 与 --out DIR（或使用 --check）")
    res = convert_sofa(args.sofa, args.out, args.taps, args.max_dirs, args.name, args.trim_onset)
    if res == 2:
        return 2
    print(json.dumps(res, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
