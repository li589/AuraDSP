#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把仓库级 MilkDrop 脚本镜像到 Flutter 资源目录。

开发源只有一处：`assets/milkdrop/`（含子目录分类，≤2 级）。
Flutter 只能打包包内 `assets/` 下的文件，所以构建前必须镜像一份到
`app/auradsp_app/assets/milkdrop/`。此前两边各存一份，改动只落一边就会
出现"开发目录有、包里没有"的漂移。

用法：
    python tools/themes/resource_pipeline/sync_milkdrop_assets.py           # 镜像
    python tools/themes/resource_pipeline/sync_milkdrop_assets.py --check   # 只核对

`--check` 在 CI/构建脚本里用：有差异就返回 1，不写盘。
"""
from __future__ import annotations

import argparse
import filecmp
import os
import shutil
import sys
import tempfile
from pathlib import Path

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

ROOT = Path(__file__).resolve().parents[3]  # tools/themes/<pkg>/ -> repo
SRC = ROOT / "assets" / "milkdrop"
DST = ROOT / "app" / "auradsp_app" / "assets" / "milkdrop"
EXTS = (".milk", ".milkdrop")


def collect(root: Path) -> dict[str, Path]:
    """相对路径 -> 绝对路径，只收脚本文件，保留子目录结构。
    TLS-168：symlink 不收（不跟随穿透出仓）。"""
    found: dict[str, Path] = {}
    if not root.is_dir():
        return found
    for path in root.rglob("*"):
        if path.is_symlink():
            continue
        if path.is_file() and path.suffix.lower() in EXTS:
            found[path.relative_to(root).as_posix()] = path
    return found


def anomalies(root: Path) -> list[str]:
    """TLS-169：--check 覆盖非脚本残留/超深目录/大小写碰撞/symlink。"""
    out = []
    if not root.is_dir():
        return out
    seen_lower: dict[str, str] = {}
    for path in sorted(root.rglob("*")):
        rel = path.relative_to(root).as_posix()
        if path.is_symlink():
            out.append(f"symlink 不应出现在镜像内: {rel}")
            continue
        if not path.is_file():
            continue
        if path.suffix.lower() not in EXTS:
            out.append(f"非脚本残留文件: {rel}")
        if len(Path(rel).parts) > 2:
            out.append(f"超深目录（选择器只读 ≤2 级）: {rel}")
        lower = rel.lower()
        if lower in seen_lower and seen_lower[lower] != rel:
            out.append(f"大小写碰撞: {seen_lower[lower]} vs {rel}")
        seen_lower[lower] = rel
    return out


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true",
                        help="只核对不写盘：有差异返回 1")
    args = parser.parse_args()

    src = collect(SRC)
    dst = collect(DST)
    if not src:
        # TLS-168：源为空拒绝执行（旧实现目标会被全删）
        print(f"[milkdrop-sync] 源目录为空或不存在，拒绝同步: {SRC}")
        return 1
    src_anomalies = anomalies(SRC)
    dst_anomalies = anomalies(DST)
    for a in src_anomalies:
        print(f"  ! 源 {a}")
    for a in dst_anomalies:
        print(f"  ! 镜像 {a}")

    added = sorted(set(src) - set(dst))
    removed = sorted(set(dst) - set(src))
    changed = sorted(
        rel for rel in set(src) & set(dst)
        if not filecmp.cmp(src[rel], dst[rel], shallow=False)
    )

    if not (added or removed or changed):
        if src_anomalies or dst_anomalies:
            print("[milkdrop-sync] 内容一致但存在结构异常（见上）")
            return 1
        print(f"[milkdrop-sync] 已同步（{len(src)} 个脚本）")
        return 0

    for rel in added:
        print(f"  + {rel}")
    for rel in changed:
        print(f"  ~ {rel}")
    for rel in removed:
        print(f"  - {rel}")

    if args.check:
        print(f"[milkdrop-sync] 存在差异: +{len(added)} ~{len(changed)} -{len(removed)}")
        return 1

    # TLS-168：临时目录全量镜像后 rename 切换（原子），中断不留
    # 半镜像；删除/写入不穿透 symlink（collect 已排除，切换整目录）。
    DST.parent.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix=".milkdrop-sync-",
                                dir=str(DST.parent)))
    try:
        for rel, src_path in src.items():
            out = tmp / rel
            out.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src_path, out)
        old = None
        if DST.exists():
            old = Path(tempfile.mkdtemp(prefix=".milkdrop-old-",
                                        dir=str(DST.parent)))
            old.rmdir()
            os.replace(DST, old)
        try:
            os.replace(tmp, DST)
        except BaseException:
            if old is not None and old.exists() and not DST.exists():
                os.replace(old, DST)
            raise
        if old is not None:
            shutil.rmtree(old, ignore_errors=True)
    finally:
        if tmp.exists():
            shutil.rmtree(tmp, ignore_errors=True)

    print(f"[milkdrop-sync] 完成: +{len(added)} ~{len(changed)} -{len(removed)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
