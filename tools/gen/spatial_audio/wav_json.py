#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""wav_json.py — WAV 文件技术元数据 JSON 清单生成器（纯标准库）。

用法：
  python tools/run.py spatial-wav-json <wav 或目录> [...] [--out out.json]
         [--stats] [--hash]

默认只读 RIFF 头（快）；--stats 完整读入计算峰值/RMS/DC；--hash 追加 SHA-256。
"""
from __future__ import annotations

import argparse
import json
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

DEFAULT_OUT = ROOT / "tools" / "data" / "spatial_audio" / "wav_inventory.json"
SKIP_DIRS = {"__MACOSX", "Backups", "peaks", "archive"}


def _iter_wavs(paths):
    seen = []
    for raw in paths:
        p = Path(raw)
        if p.is_file():
            if p.suffix.lower() == ".wav":
                seen.append(p)
        elif p.is_dir():
            for f in sorted(p.rglob("*.wav")):
                if f.name.startswith("._"):
                    continue
                if any(part in SKIP_DIRS for part in f.parts):
                    continue
                seen.append(f)
        else:
            print(f"警告: 路径不存在，已跳过: {raw}", file=sys.stderr)
    # 去重 + 稳定排序
    uniq = {}
    for f in seen:
        uniq[str(f.resolve())] = f
    return [uniq[k] for k in sorted(uniq)]


def build_inventory(paths, with_stats=False, with_hash=False):
    files = []
    summary = {"count": 0, "total_bytes": 0, "formats": {}, "channels": {}, "sample_rates": {}}
    for f in _iter_wavs(paths):
        try:
            meta = ac.probe_wav(f)
        except Exception as exc:  # noqa: BLE001
            files.append({"path": f.as_posix(), "error": str(exc)})
            continue
        rec = {
            "path": f.as_posix(),
            "bytes": meta["bytes"],
            "format": meta["format"],
            "channels": meta["channels"],
            "sample_rate": meta["sample_rate"],
            "bits": meta["bits"],
            "frames": meta["frames"],
            "duration_ms": meta["duration_ms"],
        }
        if with_stats:
            try:
                wav = ac.read_wav(f)
                left = wav["samples"][0]
                all_s = [v for ch in wav["samples"] for v in ch]
                rec["peak"] = round(ac.peak(all_s), 6)
                rec["rms"] = round(ac.rms(all_s), 6)
                rec["dc"] = round(sum(all_s) / max(1, len(all_s)), 6)
                rec["peak_db"] = round(ac.db_amp(rec["peak"]), 2)
                rec["rms_db"] = round(ac.db_amp(rec["rms"]), 2)
                rec["left_rms_db"] = round(ac.db_amp(ac.rms(left)), 2)
            except Exception as exc:  # noqa: BLE001
                rec["stats_error"] = str(exc)
        if with_hash:
            rec["sha256"] = ac.sha256_file(f)
        files.append(rec)
        summary["count"] += 1
        summary["total_bytes"] += meta["bytes"]
        summary["formats"][meta["format"]] = summary["formats"].get(meta["format"], 0) + 1
        ch = str(meta["channels"])
        summary["channels"][ch] = summary["channels"].get(ch, 0) + 1
        rt = str(meta["sample_rate"])
        summary["sample_rates"][rt] = summary["sample_rates"].get(rt, 0) + 1
    summary["total_mb"] = round(summary["total_bytes"] / (1024 * 1024), 3)
    return {
        "schema": 1,
        "generator": "tools/gen/spatial_audio/wav_json.py",
        "inputs": [Path(p).as_posix() for p in paths],
        "summary": summary,
        "files": files,
    }


def main(argv=None):
    ap = argparse.ArgumentParser(description="WAV 元数据 JSON 清单生成器")
    ap.add_argument("paths", nargs="+", help="WAV 文件或目录")
    ap.add_argument("--out", default=str(DEFAULT_OUT))
    ap.add_argument("--stats", action="store_true", help="完整读入计算峰值/RMS/DC")
    ap.add_argument("--hash", action="store_true", help="追加 SHA-256")
    args = ap.parse_args(argv)
    doc = build_inventory(args.paths, args.stats, args.hash)
    ac.write_json(args.out, doc)
    s = doc["summary"]
    print(json.dumps({"out": str(args.out), "count": s["count"],
                      "total_mb": s["total_mb"], "formats": s["formats"]},
                     ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
