#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""catalog_json.py — Spatial Sound Test Audio 数据集目录 JSON 生成器。

输出每个数据集的：许可与商用口径、文件类型统计、体积、SOFA 清单、
WAV 采样格式分布（最多抽样 200 个读取 RIFF 头）、3D/元数据文件清单。

用法：
  python tools/run.py spatial-catalog [--source DIR] [--out out.json] [--hash]

默认 --source = test/data/Spatial Sound Test Audio，
默认 --out = tools/data/spatial_audio/dataset_catalog.json（运行产物，不入库）。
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

DEFAULT_SOURCE = ROOT / "test" / "data" / "Spatial Sound Test Audio"
DEFAULT_OUT = ROOT / "tools" / "data" / "spatial_audio" / "dataset_catalog.json"

KNOWN_DATASETS = {
    "01_SADIE_II_Apache-2.0": {
        "dataset": "University of York SADIE II",
        "license": "Apache-2.0",
        "commercial_use": True,
        "obligation": "retain attribution and NOTICE",
    },
    "02_MIT_KEMAR_Permissive": {
        "dataset": "MIT Media Lab KEMAR",
        "license": "Permissive (MIT-style)",
        "commercial_use": True,
        "obligation": "cite authors",
    },
    "03_Meta_SS2_CC-BY-4.0": {
        "dataset": "Meta Sound Sphere 2 (SS2)",
        "license": "CC BY 4.0",
        "commercial_use": True,
        "obligation": "attribution + license link",
    },
    "04_HUTUBS_CC-BY-4.0": {
        "dataset": "TU Berlin HUTUBS",
        "license": "CC BY 4.0",
        "commercial_use": True,
        "obligation": "attribution + license link",
    },
    "05_SONICOM_MIT": {
        "dataset": "Imperial College SONICOM",
        "license": "MIT",
        "commercial_use": True,
        "obligation": "retain copyright/notice",
    },
    "06_TH_Koeln_KU100_CC-BY-SA": {
        "dataset": "TH Koeln Neumann KU100",
        "license": "CC BY-SA 3.0 / 4.0",
        "commercial_use": True,
        "obligation": "Share-Alike: derivatives must stay CC BY-SA",
    },
}

META_EXTS = {".obj", ".ply", ".stl", ".csv", ".json", ".md", ".txt", ".pdf", ".png", ".jpg", ".jpeg"}


def _is_junk(rel_parts):
    return any(p == "__MACOSX" for p in rel_parts) or rel_parts[-1].startswith("._")


def summarize_dataset(ds_dir, hash_files=False, sample_wav=200):
    ds_dir = Path(ds_dir)
    info = dict(KNOWN_DATASETS.get(ds_dir.name, {
        "dataset": ds_dir.name, "license": "unknown", "commercial_use": None,
        "obligation": "verify from dataset README/LICENSE",
    }))
    ext_counts = {}
    ext_bytes = {}
    file_count = 0
    total_bytes = 0
    junk = 0
    sofas = []
    meta_files = []
    wavs = []
    for p in sorted(ds_dir.rglob("*")):
        if not p.is_file():
            continue
        rel = p.relative_to(ds_dir)
        if _is_junk(rel.parts):
            junk += 1
            continue
        size = p.stat().st_size
        file_count += 1
        total_bytes += size
        ext = p.suffix.lower() or "(none)"
        ext_counts[ext] = ext_counts.get(ext, 0) + 1
        ext_bytes[ext] = ext_bytes.get(ext, 0) + size
        if ext == ".sofa":
            rec = {"path": rel.as_posix(), "bytes": size}
            if hash_files:
                rec["sha256"] = ac.sha256_file(p)
            sofas.append(rec)
        elif ext == ".wav":
            wavs.append(p)
        elif ext in META_EXTS:
            meta_files.append({"path": rel.as_posix(), "bytes": size})
    wav_formats = {}
    sampled = min(len(wavs), sample_wav)
    step = max(1, len(wavs) // sampled) if sampled else 1
    probes = wavs[::step][:sample_wav] if wavs else []
    for p in probes:
        try:
            m = ac.probe_wav(p)
            key = f"{m['format']}{m['bits']}/{m['channels']}ch/{m['sample_rate']}Hz/{m['frames']}f"
        except Exception as exc:  # noqa: BLE001
            key = f"error:{type(exc).__name__}"
        wav_formats[key] = wav_formats.get(key, 0) + 1
    info.update({
        "dir": ds_dir.name,
        "files": file_count,
        "bytes": total_bytes,
        "mb": round(total_bytes / (1024 * 1024), 2),
        "ext_counts": dict(sorted(ext_counts.items())),
        "ext_bytes": dict(sorted(ext_bytes.items())),
        "junk_files_excluded": junk,
        "sofa_count": len(sofas),
        "sofa_files": sofas,
        "wav_count": len(wavs),
        "wav_format_sample": {
            "sampled": len(probes), "of": len(wavs), "stride": step,
            "formats": dict(sorted(wav_formats.items())),
        },
        "meta_files": meta_files,
    })
    return info


def build_catalog(source_root, hash_files=False, sample_wav=200):
    root = Path(source_root)
    if not root.is_dir():
        raise SystemExit(f"数据集目录不存在: {root}")
    datasets = []
    for child in sorted(root.iterdir()):
        if not child.is_dir() or child.name.startswith(".") or child.name == "__MACOSX":
            continue
        datasets.append(summarize_dataset(child, hash_files, sample_wav))
    total_bytes = sum(d["bytes"] for d in datasets)
    total_files = sum(d["files"] for d in datasets)
    return {
        "schema": 1,
        "generator": "tools/gen/spatial_audio/catalog_json.py",
        "source": ac.rel_posix(root, ROOT) if str(root).startswith(str(ROOT)) else root.as_posix(),
        "summary": {
            "datasets": len(datasets),
            "files": total_files,
            "bytes": total_bytes,
            "mb": round(total_bytes / (1024 * 1024), 2),
            "sofa_total": sum(d["sofa_count"] for d in datasets),
            "wav_total": sum(d["wav_count"] for d in datasets),
            "licenses": sorted({d["license"] for d in datasets}),
        },
        "datasets": datasets,
    }


def main(argv=None):
    ap = argparse.ArgumentParser(description="Spatial Sound Test Audio 数据集目录 JSON 生成器")
    ap.add_argument("--source", default=str(DEFAULT_SOURCE))
    ap.add_argument("--out", default=str(DEFAULT_OUT))
    ap.add_argument("--hash", action="store_true", help="为 SOFA 文件追加 SHA-256")
    ap.add_argument("--sample-wav", type=int, default=200)
    args = ap.parse_args(argv)
    doc = build_catalog(args.source, args.hash, args.sample_wav)
    ac.write_json(args.out, doc)
    print(json.dumps({"out": str(args.out), "summary": doc["summary"]}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
