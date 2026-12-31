#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""package_dataset.py — 把 Spatial Sound Test Audio 打包为可复现 zip + manifest JSON。

- 排除 __MACOSX/ 与 ._* 元数据垃圾
- 固定条目顺序与时间戳（2026-12-31 00:00:00），同一输入产出同一 zip
- 压缩默认 deflate level 1（速度优先）；--store 直接存储；--level N 可调
- 包内根目录写入 PACKAGE_MANIFEST.json；包旁写同名 .json（含 zip SHA-256）

默认输出：dist/spatial-sound-test-audio-2026-12-31.zip（dist/ 已被 gitignore）

用法：
  python tools/run.py spatial-pack [--src DIR] [--out ZIP] [--store] [--level 1]
"""
from __future__ import annotations

import argparse
import json
import sys
import zipfile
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
import catalog_json as cat  # noqa: E402

DEFAULT_SRC = ROOT / "test" / "data" / "Spatial Sound Test Audio"
DEFAULT_OUT = ROOT / "dist" / "spatial-sound-test-audio-2026-12-31.zip"
FIXED_DT = (2026, 12, 31, 0, 0, 0)


def _collect_files(src):
    files = []
    junk = 0
    for p in sorted(src.rglob("*")):
        if not p.is_file():
            continue
        rel = p.relative_to(src)
        if any(part == "__MACOSX" for part in rel.parts) or rel.name.startswith("._"):
            junk += 1
            continue
        files.append((rel.as_posix(), p))
    files.sort(key=lambda x: x[0])
    return files, junk


def _zinfo(name, compress_type):
    zi = zipfile.ZipInfo(name, date_time=FIXED_DT)
    zi.compress_type = compress_type
    zi.external_attr = 0o644 << 16
    zi.create_system = 3
    return zi


def package(src=DEFAULT_SRC, out=DEFAULT_OUT, store=False, level=1, manifest_path=None):
    src = Path(src)
    if not src.is_dir():
        raise SystemExit(f"源目录不存在: {src}")
    out = Path(out)
    out.parent.mkdir(parents=True, exist_ok=True)
    files, junk = _collect_files(src)
    catalog = cat.build_catalog(src, hash_files=False)
    manifest = {
        "schema": 1,
        "package": out.stem,
        "created": "2026-12-31",
        "generator": "tools/gen/spatial_audio/package_dataset.py",
        "source": "test/data/Spatial Sound Test Audio",
        "file_count": len(files),
        "total_bytes": sum(p.stat().st_size for _, p in files),
        "junk_files_excluded": junk,
        "license_summary": [
            {"dir": d["dir"], "dataset": d["dataset"], "license": d["license"],
             "commercial_use": d["commercial_use"], "obligation": d["obligation"],
             "files": d["files"], "mb": d["mb"]}
            for d in catalog["datasets"]
        ],
        "excluded": ["**/__MACOSX/**", "**/._*"],
    }
    manifest_bytes = (json.dumps(manifest, ensure_ascii=False, indent=1) + "\n").encode("utf-8")
    compress = zipfile.ZIP_STORED if store else zipfile.ZIP_DEFLATED
    with zipfile.ZipFile(out, "w", compression=compress) as zf:
        zf.writestr(_zinfo("PACKAGE_MANIFEST.json", zipfile.ZIP_STORED), manifest_bytes)
        for rel, p in files:
            zi = _zinfo(rel, compress)
            if store:
                zf.writestr(zi, p.read_bytes())
            else:
                zf.writestr(zi, p.read_bytes(), compresslevel=level)
    zip_sha = ac.sha256_file(out)
    manifest["zip"] = {"name": out.name, "bytes": out.stat().st_size, "sha256": zip_sha}
    manifest_path = Path(manifest_path) if manifest_path else out.with_suffix(".json")
    ac.write_json(manifest_path, manifest)
    return {
        "zip": str(out),
        "zip_bytes": out.stat().st_size,
        "zip_mb": round(out.stat().st_size / (1024 * 1024), 2),
        "zip_sha256": zip_sha,
        "manifest": str(manifest_path),
        "entries": len(files) + 1,
        "junk_excluded": junk,
    }


def main(argv=None):
    ap = argparse.ArgumentParser(description="Spatial Sound Test Audio 打包器（zip + manifest）")
    ap.add_argument("--src", default=str(DEFAULT_SRC))
    ap.add_argument("--out", default=str(DEFAULT_OUT))
    ap.add_argument("--manifest", default=None)
    ap.add_argument("--store", action="store_true", help="不压缩（最快）")
    ap.add_argument("--level", type=int, default=1, help="deflate 压缩级别 0-9（默认 1）")
    args = ap.parse_args(argv)
    res = package(args.src, args.out, args.store, args.level, args.manifest)
    print(json.dumps(res, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
