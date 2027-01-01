#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""head3d_json.py — 头部 3D 网格（OBJ / PLY）与人体测量 CSV 的 JSON / 可视化生成器。

子命令：
  mesh <obj|ply> [--out foo.json] [--svg foo.svg] [--preview 4000]
      解析 OBJ 或 PLY（ascii / binary_little_endian / binary_big_endian）：
      顶点/面数、包围盒、中心、表面积、有符号体积估算，
      输出 JSON（含抽稀后的预览点云）和三视图 SVG（正/侧/顶）。
  anthropometry <csv> [--out foo.json]
      CSV → JSON（列名、行记录、数值列统计）。

网格单位未定义（HUTUBS PLY 与 SADIE H3 OBJ 均为 mm 量级，JSON 中不做换算）。

用法：
  python tools/run.py spatial-head3d mesh <obj|ply> [--out ...] [--svg ...]
  python tools/run.py spatial-head3d anthropometry <csv> [--out ...]
"""
from __future__ import annotations

import argparse
import csv
import json
import math
import struct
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

DEFAULT_DATA_DIR = ROOT / "tools" / "data" / "spatial_audio"

_PLY_TYPES = {
    "char": "b", "int8": "b", "uchar": "B", "uint8": "B",
    "short": "h", "int16": "h", "ushort": "H", "uint16": "H",
    "int": "i", "int32": "i", "uint": "I", "uint32": "I",
    "float": "f", "float32": "f", "double": "d", "float64": "d",
}


def _accumulate_face(verts, idx, area, vol6):
    if len(idx) < 3:
        return area, vol6
    n = len(verts)
    if min(idx) < 0 or max(idx) >= n:
        return area, vol6
    v0 = verts[idx[0]]
    for j in range(1, len(idx) - 1):
        v1 = verts[idx[j]]
        v2 = verts[idx[j + 1]]
        ax, ay, az = v1[0] - v0[0], v1[1] - v0[1], v1[2] - v0[2]
        bx, by, bz = v2[0] - v0[0], v2[1] - v0[1], v2[2] - v0[2]
        cx = ay * bz - az * by
        cy = az * bx - ax * bz
        cz = ax * by - ay * bx
        area += 0.5 * math.sqrt(cx * cx + cy * cy + cz * cz)
        vol6 += (v0[0] * (v1[1] * v2[2] - v1[2] * v2[1])
                 + v0[1] * (v1[2] * v2[0] - v1[0] * v2[2])
                 + v0[2] * (v1[0] * v2[1] - v1[1] * v2[0]))
    return area, vol6


def _parse_ply(path):
    """解析 PLY（ascii / 二进制小端/大端），返回与 _parse_obj 同构的字典。"""
    with Path(path).open("rb") as f:
        header = []
        while True:
            raw = f.readline()
            if not raw:
                raise SystemExit(f"PLY 头不完整: {path}")
            line = raw.decode("ascii", "replace").strip()
            header.append(line)
            if line == "end_header":
                break
        fmt = "ascii"
        elements = []
        for line in header:
            parts = line.split()
            if not parts:
                continue
            if parts[0] == "format" and len(parts) >= 2:
                fmt = parts[1]
            elif parts[0] == "element" and len(parts) >= 3:
                elements.append({"name": parts[1], "count": int(parts[2]), "props": []})
            elif parts[0] == "property" and elements:
                if parts[1] == "list" and len(parts) >= 5:
                    elements[-1]["props"].append(("list", parts[2], parts[3], parts[4]))
                elif len(parts) >= 3:
                    elements[-1]["props"].append(("scalar", parts[1], parts[2]))
        verts = []
        n_faces = 0
        area = 0.0
        vol6 = 0.0
        if fmt == "ascii":
            tokens = f.read().decode("utf-8", "replace").split()
            it = iter(tokens)
            for el in elements:
                for _ in range(el["count"]):
                    scalars = {}
                    lists = {}
                    for prop in el["props"]:
                        if prop[0] == "scalar":
                            scalars[prop[2]] = float(next(it))
                        else:
                            cnt = int(next(it))
                            lists[prop[3]] = [int(next(it)) for _ in range(cnt)]
                    if el["name"] == "vertex":
                        verts.append((scalars.get("x", 0.0), scalars.get("y", 0.0),
                                      scalars.get("z", 0.0)))
                    elif el["name"] == "face":
                        idx = lists.get("vertex_indices") or lists.get("vertex_index") or []
                        n_faces += 1
                        area, vol6 = _accumulate_face(verts, idx, area, vol6)
        elif fmt in ("binary_little_endian", "binary_big_endian"):
            endian = "<" if fmt == "binary_little_endian" else ">"
            data = f.read()
            off = 0
            for el in elements:
                props = el["props"]
                all_scalar = all(p[0] == "scalar" for p in props)
                if all_scalar:
                    codes = "".join(_PLY_TYPES[p[1]] for p in props)
                    rec = struct.Struct(endian + codes)
                    names = [p[2] for p in props]
                    for _ in range(el["count"]):
                        vals = rec.unpack_from(data, off)
                        off += rec.size
                        if el["name"] == "vertex":
                            rec_d = dict(zip(names, vals))
                            verts.append((float(rec_d.get("x", 0.0)),
                                          float(rec_d.get("y", 0.0)),
                                          float(rec_d.get("z", 0.0))))
                else:
                    for _ in range(el["count"]):
                        scalars = {}
                        lists = {}
                        for prop in props:
                            if prop[0] == "scalar":
                                code = _PLY_TYPES[prop[1]]
                                val = struct.unpack_from(endian + code, data, off)[0]
                                off += struct.calcsize(code)
                                scalars[prop[2]] = val
                            else:
                                cnt_code = _PLY_TYPES[prop[1]]
                                cnt = struct.unpack_from(endian + cnt_code, data, off)[0]
                                off += struct.calcsize(cnt_code)
                                idx_code = _PLY_TYPES[prop[2]]
                                if cnt:
                                    idx = list(struct.unpack_from(
                                        endian + str(cnt) + idx_code, data, off))
                                    off += cnt * struct.calcsize(idx_code)
                                else:
                                    idx = []
                                lists[prop[3]] = idx
                        if el["name"] == "face":
                            idx = lists.get("vertex_indices") or lists.get("vertex_index") or []
                            n_faces += 1
                            area, vol6 = _accumulate_face(verts, idx, area, vol6)
        else:
            raise SystemExit(f"不支持的 PLY 格式 {fmt}: {path}")
    if not verts:
        raise SystemExit(f"PLY 中没有顶点: {path}")
    xs = [v[0] for v in verts]
    ys = [v[1] for v in verts]
    zs = [v[2] for v in verts]
    bbox = {"min": [min(xs), min(ys), min(zs)], "max": [max(xs), max(ys), max(zs)]}
    return {
        "verts": verts,
        "normals": 0,
        "texcoords": 0,
        "objects": [],
        "groups": [],
        "faces": n_faces,
        "area": area,
        "volume": abs(vol6) / 6.0,
        "bbox": bbox,
        "size": [bbox["max"][i] - bbox["min"][i] for i in range(3)],
        "center": [(bbox["max"][i] + bbox["min"][i]) / 2.0 for i in range(3)],
        "mesh_format": "ply",
    }


def _parse_mesh(path):
    if Path(path).suffix.lower() == ".ply":
        return _parse_ply(path)
    return _parse_obj(path)


def _parse_obj(path):
    verts = []
    normals = 0
    texcoords = 0
    objects = []
    groups = []
    n_faces = 0
    area = 0.0
    vol6 = 0.0
    with Path(path).open("r", encoding="utf-8", errors="ignore") as f:
        for line in f:
            if not line or line[0] == "#":
                continue
            parts = line.split()
            if not parts:
                continue
            k = parts[0]
            if k == "v" and len(parts) >= 4:
                verts.append((float(parts[1]), float(parts[2]), float(parts[3])))
            elif k == "vn":
                normals += 1
            elif k == "vt":
                texcoords += 1
            elif k == "o":
                objects.append(" ".join(parts[1:]))
            elif k == "g":
                groups.append(" ".join(parts[1:]))
            elif k == "f" and len(parts) >= 4:
                n_faces += 1
                idx = []
                for tok in parts[1:]:
                    i = int(tok.split("/")[0])
                    idx.append(i - 1 if i > 0 else len(verts) + i)
                if not idx or min(idx) < 0 or max(idx) >= len(verts):
                    continue
                v0 = verts[idx[0]]
                for j in range(1, len(idx) - 1):
                    v1 = verts[idx[j]]
                    v2 = verts[idx[j + 1]]
                    ax, ay, az = v1[0] - v0[0], v1[1] - v0[1], v1[2] - v0[2]
                    bx, by, bz = v2[0] - v0[0], v2[1] - v0[1], v2[2] - v0[2]
                    cx = ay * bz - az * by
                    cy = az * bx - ax * bz
                    cz = ax * by - ay * bx
                    area += 0.5 * math.sqrt(cx * cx + cy * cy + cz * cz)
                    # 有符号体积：dot(v0, cross(v1, v2)) / 6
                    vol6 += (v0[0] * (v1[1] * v2[2] - v1[2] * v2[1])
                             + v0[1] * (v1[2] * v2[0] - v1[0] * v2[2])
                             + v0[2] * (v1[0] * v2[1] - v1[1] * v2[0]))
    if not verts:
        raise SystemExit(f"OBJ 中没有顶点: {path}")
    xs = [v[0] for v in verts]
    ys = [v[1] for v in verts]
    zs = [v[2] for v in verts]
    bbox = {"min": [min(xs), min(ys), min(zs)], "max": [max(xs), max(ys), max(zs)]}
    size = [bbox["max"][i] - bbox["min"][i] for i in range(3)]
    center = [(bbox["max"][i] + bbox["min"][i]) / 2.0 for i in range(3)]
    return {
        "verts": verts,
        "normals": normals,
        "texcoords": texcoords,
        "objects": objects,
        "groups": groups,
        "faces": n_faces,
        "area": area,
        "volume": abs(vol6) / 6.0,
        "bbox": bbox,
        "size": size,
        "center": center,
    }


def build_mesh_json(path, preview=4000, with_preview=True):
    m = _parse_mesh(path)
    stride = max(1, len(m["verts"]) // max(1, preview))
    pts = [[round(v[0], 3), round(v[1], 3), round(v[2], 3)] for v in m["verts"][::stride]]
    doc = {
        "schema": 1,
        "generator": "tools/gen/spatial_audio/head3d_json.py",
        "source": Path(path).as_posix(),
        "mesh_format": m.get("mesh_format", "obj"),
        "vertices": len(m["verts"]),
        "normals": m["normals"],
        "texcoords": m["texcoords"],
        "faces": m["faces"],
        "objects": m["objects"][:20],
        "groups": m["groups"][:20],
        "bbox": {"min": [round(v, 3) for v in m["bbox"]["min"]],
                 "max": [round(v, 3) for v in m["bbox"]["max"]]},
        "size": [round(v, 3) for v in m["size"]],
        "center": [round(v, 3) for v in m["center"]],
        "surface_area": round(m["area"], 6),
        "volume_estimate": round(m["volume"], 6),
        "units": "unknown (OBJ unitless)",
    }
    if with_preview:
        doc["preview"] = {"stride": stride, "count": len(pts), "points": pts}
    return doc, m


def render_mesh_svg(m, out_path, title=None, max_points=4000):
    W, H = 1200, 440
    verts = m["verts"]
    stride = max(1, len(verts) // max_points)
    pts = verts[::stride]
    bmin = m["bbox"]["min"]
    bmax = m["bbox"]["max"]
    ctr = m["center"]
    span = max(m["size"]) * 0.55 or 1.0
    views = [
        ("Front (X-Y)", 0, 1, W / 6.0),
        ("Side (Z-Y)", 2, 1, W / 2.0),
        ("Top (X-Z)", 0, 2, 5 * W / 6.0),
    ]
    body = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="Segoe UI, Arial, sans-serif">',
            f'<rect width="{W}" height="{H}" fill="#fff"/>',
            f'<text x="20" y="22" font-size="14" font-weight="bold" fill="#111">{ac.xml_escape(title or "Head 3D scan")} — {len(verts)} vertices · {m["faces"]} faces</text>']
    for name, ai, bi, cx in views:
        cy = 240.0
        scale = 185.0 / span
        body.append(f'<text x="{cx:.1f}" y="48" font-size="12" text-anchor="middle" fill="#333">{name}</text>')
        body.append(f'<line x1="{cx - 190:.1f}" y1="{cy}" x2="{cx + 190:.1f}" y2="{cy}" stroke="#eee"/>')
        body.append(f'<line x1="{cx:.1f}" y1="60" x2="{cx:.1f}" y2="420" stroke="#eee"/>')
        for v in pts:
            x = cx + (v[ai] - ctr[ai]) * scale
            y = cy - (v[bi] - ctr[bi]) * scale
            body.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="0.9" fill="#333" fill-opacity="0.32"/>')
    body.append(f'<text x="20" y="{H - 8}" font-size="10" fill="#666">bbox size: {[round(v, 2) for v in m["size"]]} (OBJ units) · preview stride {stride}</text>')
    body.append("</svg>")
    Path(out_path).parent.mkdir(parents=True, exist_ok=True)
    Path(out_path).write_text("\n".join(body), encoding="utf-8")


def build_anthropometry_json(path):
    with Path(path).open("r", encoding="utf-8-sig", newline="") as f:
        reader = csv.DictReader(f)
        cols = reader.fieldnames or []
        rows = []
        for r in reader:
            rec = {}
            for k in cols:
                raw = (r.get(k) or "").strip()
                if k.lower() in ("subjectid", "subject", "id"):
                    rec[k] = raw
                else:
                    try:
                        rec[k] = float(raw) if raw != "" else None
                    except ValueError:
                        rec[k] = raw
            rows.append(rec)
    stats = {}
    for k in cols:
        vals = [r[k] for r in rows if isinstance(r.get(k), float)]
        if vals:
            stats[k] = {"min": round(min(vals), 4), "max": round(max(vals), 4),
                        "mean": round(sum(vals) / len(vals), 4), "n": len(vals)}
    return {
        "schema": 1,
        "generator": "tools/gen/spatial_audio/head3d_json.py",
        "source": Path(path).as_posix(),
        "columns": cols,
        "row_count": len(rows),
        "stats": stats,
        "rows": rows,
    }


def main(argv=None):
    ap = argparse.ArgumentParser(description="头部 3D 网格 / 人体测量 JSON 与可视化")
    sub = ap.add_subparsers(dest="cmd", required=True)

    m = sub.add_parser("mesh", help="OBJ/PLY → JSON + 三视图 SVG")
    m.add_argument("obj", help="OBJ 或 PLY 文件路径")
    m.add_argument("--out", default=None)
    m.add_argument("--svg", default=None)
    m.add_argument("--preview", type=int, default=4000)
    m.add_argument("--no-preview", action="store_true")

    a = sub.add_parser("anthropometry", help="人体测量 CSV → JSON")
    a.add_argument("csv")
    a.add_argument("--out", default=None)

    args = ap.parse_args(argv)
    if args.cmd == "mesh":
        src = Path(args.obj)
        out = Path(args.out) if args.out else DEFAULT_DATA_DIR / (src.stem + "_mesh.json")
        svg = Path(args.svg) if args.svg else DEFAULT_DATA_DIR / (src.stem + "_views.svg")
        doc, model = build_mesh_json(src, args.preview, not args.no_preview)
        ac.write_json(out, doc)
        render_mesh_svg(model, svg, src.name)
        print(json.dumps({"json": str(out), "svg": str(svg),
                          "vertices": doc["vertices"], "faces": doc["faces"],
                          "bbox_size": doc["size"], "surface_area": doc["surface_area"],
                          "volume_estimate": doc["volume_estimate"]}, ensure_ascii=False))
        return 0
    if args.cmd == "anthropometry":
        src = Path(args.csv)
        out = Path(args.out) if args.out else DEFAULT_DATA_DIR / (src.stem + "_anthropometry.json")
        doc = build_anthropometry_json(src)
        ac.write_json(out, doc)
        print(json.dumps({"json": str(out), "columns": len(doc["columns"]),
                          "rows": doc["row_count"]}, ensure_ascii=False))
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
